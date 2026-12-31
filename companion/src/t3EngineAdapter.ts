import * as NodeCrypto from "node:crypto";
import * as NodePath from "node:path";

import {
  CommandId,
  MessageId,
  ProjectId,
  RuntimeRequestId,
  ThreadId,
  TurnItemId,
} from "@t3tools/contracts/baseSchemas";
import {
  ORCHESTRATION_PROTOCOL_HEADER,
  ORCHESTRATION_PROTOCOL_VERSION,
} from "@t3tools/contracts/environment";
import type { OrchestrationProjectShell } from "@t3tools/contracts/orchestrationProject";
import {
  isListedThreadLineage,
  type OrchestrationV2Command,
  type OrchestrationV2ShellStreamItem,
  type OrchestrationV2ThreadShell,
} from "@t3tools/contracts/orchestrationV2";
import type { ProviderInstanceId } from "@t3tools/contracts/providerInstance";
import type { RuntimeMode } from "@t3tools/contracts/providerPolicy";
import * as Deferred from "effect/Deferred";
import * as Effect from "effect/Effect";
import * as Fiber from "effect/Fiber";
import * as Stream from "effect/Stream";

import {
  createCompanion,
  formatSubjectKey,
  normalizeAnswerMap,
} from "./companion.ts";
import {
  type ExternalLocalEngineConfig,
  type ManagedHeadlessEngineConfig,
  type T3EngineConnectionConfig,
  bootstrapEngineEndpoint,
  connectEngineRpc,
  subscribeEffectStream,
} from "./engineBootstrap.ts";
import { resolveAndValidateWorkspaceDirectory } from "./paths.ts";
import { inferProviderId } from "./providerIdentity.ts";
import { redactSecrets, sanitizeDisplayLabel } from "./privacy.ts";
import {
  DEFAULT_SCRATCH_CLEANUP_SETTINGS,
  createScratchWorkspace,
} from "./scratchWorkspace.ts";
import {
  PERMISSION_REQUEST_KINDS,
  type PendingApprovalDetails,
  extractThreadInspectionDetail,
  findLastItem,
  mapThreadShellToObservation,
  mapTurnItemsToHistoryEntries,
  resolveCheckpointDiffQuery,
  resolveThreadWorkspaceDir,
  unwrapTurnItem,
} from "./t3Projection.ts";
import { createT3ProviderAdmin } from "./t3ProviderAdmin.ts";
import {
  type Companion,
  CompanionCommandError,
  type CompanionOptions,
  type SourceSubjectObservation,
  type SubjectKey,
} from "./types.ts";

export const T3_ENGINE_SOURCE_ID = "t3-engine";

export type {
  ExternalLocalEngineConfig,
  ManagedHeadlessEngineConfig,
  T3EngineConnectionConfig,
};

export interface StartCompanionRuntimeOptions {
  readonly companion?: Companion;
  readonly companionOptions?: Omit<CompanionOptions, "engineMode">;
  readonly engine?: T3EngineConnectionConfig;
  readonly scratchCleanupIntervalMs?: number;
  readonly scratchCleanupNow?: () => Date;
}

export interface CompanionRuntime {
  readonly companion: Companion;
  readonly engineEndpoint: string;
  readonly environmentId: string;
  dispose(): Promise<void>;
}

export async function startCompanionRuntime(
  options: StartCompanionRuntimeOptions = {},
): Promise<CompanionRuntime> {
  const engineCfg: T3EngineConnectionConfig = options.engine ?? { mode: "managed-headless" };
  const endpoint = await bootstrapEngineEndpoint(engineCfg, {
    hasCustomCompanionPaths: Boolean(
      options.companionOptions?.stateFile || options.companionOptions?.settingsFile,
    ),
  });
  const { mode, origin, bearerToken, stateFile, scratchWorkspaceDir, settingsFile } = endpoint;

  const companion =
    options.companion ??
    createCompanion({
      stateFile,
      scratchWorkspaceDir,
      ...(settingsFile !== undefined ? { settingsFile } : {}),
      ...options.companionOptions,
      engineMode: mode,
    });

  let disposed = false;

  let rpcConnection;
  try {
    rpcConnection = await connectEngineRpc({
      origin,
      bearerToken,
      onDisconnect: () => {
        if (!disposed) {
          companion.markSourceDisconnected(T3_ENGINE_SOURCE_ID, {
            diagnostic: "Engine WebSocket connection closed",
          });
        }
      },
    });
  } catch (error) {
    await endpoint.stopManagedServer();
    throw error;
  }

  const { environmentId, rpcClient } = rpcConnection;
  const firstSnapshotReady = Effect.runSync(Deferred.make<void, unknown>());

  const projectsById = new Map<string, OrchestrationProjectShell>();
  const projectIdByWorkspaceRoot = new Map<string, ProjectId>();
  const threadsById = new Map<string, OrchestrationV2ThreadShell>();
  const questionsByRequestId = new Map<string, ReadonlyArray<any>>();
  const approvalDetailsByRequestId = new Map<string, PendingApprovalDetails>();
  const inFlightRequestDetails = new Map<string, Promise<void>>();
  let epoch = Date.now();
  let lastEngineSequence = 0;
  let adapterSequence = 0;

  const upsertProject = (project: OrchestrationProjectShell) => {
    const previous = projectsById.get(project.id);
    if (
      previous &&
      NodePath.resolve(previous.workspaceRoot) !== NodePath.resolve(project.workspaceRoot)
    ) {
      projectIdByWorkspaceRoot.delete(NodePath.resolve(previous.workspaceRoot));
    }
    projectsById.set(project.id, project);
    projectIdByWorkspaceRoot.set(NodePath.resolve(project.workspaceRoot), project.id);
  };

  const removeProject = (projectId: string) => {
    const removed = projectsById.get(projectId);
    if (removed) {
      projectIdByWorkspaceRoot.delete(NodePath.resolve(removed.workspaceRoot));
    }
    projectsById.delete(projectId);
  };

  const clearCachedRequestDetails = (requestId: string | undefined) => {
    if (!requestId) return;
    questionsByRequestId.delete(requestId);
    approvalDetailsByRequestId.delete(requestId);
  };

  const isVisibleThread = (thread: OrchestrationV2ThreadShell) =>
    isListedThreadLineage(thread.lineage) || thread.lineage.relationshipToParent === "subagent";

  const cleanupNow =
    options.scratchCleanupNow ?? options.companionOptions?.now ?? (() => new Date());

  const scratchWorkspace = await createScratchWorkspace({
    mode,
    initialScratchWorkspaceDir: scratchWorkspaceDir,
    initialRecreatedThreadIds: companion
      .getSnapshot()
      .subjects.filter((s) => s.scratchFolderState === "recreated")
      .map((s) => s.key.nativeId),
    now: cleanupNow,
    getThreadById: (threadId) => threadsById.get(threadId),
    getLiveThreads: () => Array.from(threadsById.values()),
    getProjectById: (projectId) => projectsById.get(projectId),
    getLiveProjects: () => Array.from(projectsById.values()),
    onThreadStateChanged: (threadId, fallbackThread) => {
      const live = threadsById.get(threadId) ?? fallbackThread;
      if (live && isVisibleThread(live)) {
        publishThread(live);
      }
    },
    onPromoted: (updatedProject, affectedThreads) => {
      upsertProject(updatedProject);
      for (const candidate of affectedThreads) {
        const latest = threadsById.get(candidate.id) ?? candidate;
        const updatedThread: OrchestrationV2ThreadShell = {
          ...latest,
          projectId: updatedProject.id,
          worktreePath: null,
        };
        threadsById.set(updatedThread.id, updatedThread);
        if (isVisibleThread(updatedThread)) {
          publishThread(updatedThread);
        }
      }
    },
    onThreadRestored: (candidate, originalScratchProjectId, sourceFolder) => {
      const latest = threadsById.get(candidate.id) ?? candidate;
      const restored: OrchestrationV2ThreadShell = {
        ...latest,
        projectId: originalScratchProjectId,
        worktreePath: sourceFolder,
      };
      threadsById.set(restored.id, restored);
      if (isVisibleThread(restored)) {
        publishThread(restored);
      }
    },
    onProjectRemoved: (projectId) => removeProject(projectId),
    promotionEngine: {
      createProjectFromThread: (threadId) =>
        Effect.runPromise(rpcClient["projects.createFromThread"]({ threadId })),
      updateProject: ({ projectId, title, workspaceRoot }) =>
        Effect.runPromise(
          rpcClient["projects.mutate"]({
            type: "project.update",
            commandId: CommandId.make(NodeCrypto.randomUUID()),
            projectId,
            title,
            ...(workspaceRoot !== undefined ? { workspaceRoot } : {}),
          }),
        ),
      deleteProject: (projectId) =>
        Effect.runPromise(
          rpcClient["projects.mutate"]({
            type: "project.delete",
            commandId: CommandId.make(NodeCrypto.randomUUID()),
            projectId,
          }),
        ).then(() => undefined),
      moveThreadWorkspace: (input) =>
        Effect.runPromise(rpcClient["threads.moveWorkspace"](input)),
    },
    onLog: (level, message, fields) => {
      options.companionOptions?.onLog?.({ level, message, ...(fields ? { fields } : {}) });
    },
  });

  const workspaceForThread = (thread: OrchestrationV2ThreadShell) =>
    scratchWorkspace.isRootKnown()
      ? resolveThreadWorkspaceDir(
          thread,
          projectsById,
          scratchWorkspace.isScratchProject(thread.projectId),
        )
      : undefined;

  const providerAdmin = createT3ProviderAdmin({
    rpc: {
      getServerConfig: async () => {
        const config = await Effect.runPromise(rpcClient["server.getConfig"]({}));
        scratchWorkspace.updateScratchRoot(config.scratchWorkspaceRoot);
        return config;
      },
      updateSettings: (input) =>
        Effect.runPromise(rpcClient["server.updateSettings"](input as any)),
      refreshProviders: (input) =>
        Effect.runPromise(rpcClient["server.refreshProviders"](input)),
      authStart: (input) => Effect.runPromise(rpcClient["provider.auth.start"](input)),
      authRespond: (input) =>
        Effect.runPromise(
          rpcClient["provider.auth.respond"]({
            instanceId: input.instanceId,
            flowId: input.flowId as any,
            interactionId: input.interactionId as any,
            response: {
              type: "credentials",
              values: input.values,
            },
          }),
        ),
      authSubscribe: (input, callbacks) =>
        subscribeEffectStream(rpcClient["provider.auth.subscribe"](input), callbacks),
      authCancel: (input) =>
        Effect.runPromise(
          rpcClient["provider.auth.cancel"]({
            instanceId: input.instanceId,
            flowId: input.flowId as any,
          }),
        ),
      authLogout: (input) => Effect.runPromise(rpcClient["provider.auth.logout"](input)),
      installStart: (input) => Effect.runPromise(rpcClient["provider.install.start"](input)),
      installSubscribe: (input, callbacks) =>
        subscribeEffectStream(rpcClient["provider.install.subscribe"](input), callbacks),
    },
    getPublishedProviders: () => companion.getSnapshot().engine.providers,
    publishProviders: (providers, statusOptions) =>
      companion.setEngineStatus({ providers }, statusOptions),
  });

  const mapThread = (thread: OrchestrationV2ThreadShell): SourceSubjectObservation | null => {
    const threadIsScratch = scratchWorkspace.isScratchProject(thread.projectId);
    const scratchFolderState = threadIsScratch
      ? scratchWorkspace.getFolderState(thread.id)
      : undefined;
    return mapThreadShellToObservation({
      environmentId,
      thread,
      projectsById,
      isScratch: threadIsScratch,
      ...(scratchFolderState !== undefined ? { scratchFolderState } : {}),
      threadsById,
      questionsByRequestId,
      approvalDetailsByRequestId,
      providerIdByInstanceId: providerAdmin.providerIdByInstanceId,
    });
  };

  const publishThread = (thread: OrchestrationV2ThreadShell) => {
    const subject = mapThread(thread);
    if (!subject) return;
    adapterSequence += 1;
    companion.ingestSourceEvent({
      sourceId: T3_ENGINE_SOURCE_ID,
      epoch,
      sequence: adapterSequence,
      eventId: `engine-seq-${lastEngineSequence}-${adapterSequence}`,
      kind: "subject.upsert",
      subject,
    });
  };

  const resolvePendingRuntimeRequestDetails = async (
    threadId: string,
    requestId: string,
    requestKind: string,
  ) => {
    const isUserInput = requestKind === "user_input";
    const isApproval = PERMISSION_REQUEST_KINDS.has(requestKind);
    if (!isUserInput && !isApproval) return;
    if (isUserInput && questionsByRequestId.has(requestId)) return;
    if (isApproval && approvalDetailsByRequestId.has(requestId)) return;
    const existingInFlight = inFlightRequestDetails.get(requestId);
    if (existingInFlight) {
      await existingInFlight;
      return;
    }

    const run = (async () => {
      try {
        const projection: any = await Effect.runPromise(
          rpcClient["orchestration.getThreadProjection"]({ threadId: ThreadId.make(threadId) }),
        );
        const thread = threadsById.get(threadId);
        if (disposed || !thread || thread.pendingRuntimeRequest?.id !== requestId) {
          return;
        }
        const items: any[] = projection?.turnItems ?? [];
        let updated = false;

        if (isUserInput) {
          const userInputItem = findLastItem(
            items,
            (ti: any) => ti.type === "user_input_request" && ti.requestId === requestId,
          );
          if (userInputItem?.questions && userInputItem.questions.length > 0) {
            questionsByRequestId.set(requestId, userInputItem.questions);
            updated = true;
          }
        } else if (isApproval) {
          const approvalItem = findLastItem(
            items,
            (ti: any) => ti.type === "approval_request" && ti.requestId === requestId,
          );
          if (approvalItem) {
            approvalDetailsByRequestId.set(requestId, {
              ...(typeof approvalItem.prompt === "string" ? { prompt: approvalItem.prompt } : {}),
              ...(typeof approvalItem.reason === "string" ? { reason: approvalItem.reason } : {}),
              ...(typeof approvalItem.appName === "string" ? { appName: approvalItem.appName } : {}),
              ...(Array.isArray(approvalItem.options) ? { options: approvalItem.options } : {}),
            });
            updated = true;
          }
        }

        if (updated) publishThread(thread);
      } catch {
        /* non-fatal fallback */
      } finally {
        inFlightRequestDetails.delete(requestId);
      }
    })();
    inFlightRequestDetails.set(requestId, run);
    await run;
  };

  await providerAdmin.refreshProviderStatus();

  const handleStreamItem = (item: OrchestrationV2ShellStreamItem) => {
    if (item.kind === "synchronized" || item.kind === "snapshot-required") {
      return;
    }

    if (item.kind === "snapshot") {
      // Upstream enrichment snapshots update project metadata only; their empty
      // thread list is not an authoritative replacement of the watched threads.
      if (item.resolvedRepositoryIdentityRoots !== undefined) {
        for (const project of item.snapshot.projects) {
          projectsById.set(project.id, project);
          projectIdByWorkspaceRoot.set(NodePath.resolve(project.workspaceRoot), project.id);
        }
        return;
      }
      epoch += 1;
      lastEngineSequence = item.snapshot.snapshotSequence;
      adapterSequence = 1;
      projectsById.clear();
      projectIdByWorkspaceRoot.clear();
      threadsById.clear();

      for (const proj of item.snapshot.projects) {
        projectsById.set(proj.id, proj);
        projectIdByWorkspaceRoot.set(NodePath.resolve(proj.workspaceRoot), proj.id);
      }
      for (const thread of item.snapshot.threads) {
        if (thread.deletedAt === null && thread.archivedAt === null) {
          threadsById.set(thread.id, thread);
          scratchWorkspace.reconcileSnapshotThread(thread);
        }
      }

      const observations: SourceSubjectObservation[] = [];
      for (const thread of threadsById.values()) {
        if (!isVisibleThread(thread)) continue;
        if (thread.pendingRuntimeRequest !== null) {
          resolvePendingRuntimeRequestDetails(
            thread.id,
            thread.pendingRuntimeRequest.id,
            thread.pendingRuntimeRequest.kind,
          );
        }
        const mapped = mapThread(thread);
        if (mapped) {
          observations.push(mapped);
        }
      }

      companion.setEngineStatus({
        mode,
        connected: true,
        endpoint: origin,
        environmentId,
        diagnostic: "Connected",
      });
      companion.ingestSourceSnapshot({
        sourceId: T3_ENGINE_SOURCE_ID,
        epoch,
        sequence: adapterSequence,
        subjects: observations,
      });
      for (const thread of threadsById.values()) {
        if (isVisibleThread(thread)) {
          void scratchWorkspace.refreshSettledFolderState(thread);
        }
      }
      Effect.runSync(Deferred.succeed(firstSnapshotReady, undefined));
      return;
    }

    if (item.sequence > lastEngineSequence) {
      lastEngineSequence = item.sequence;
    }

    if (item.kind === "project.updated" || item.kind === "project.removed") {
      if (item.kind === "project.updated") {
        upsertProject(item.project);
        for (const thread of threadsById.values()) {
          if (thread.projectId === item.project.id && isVisibleThread(thread)) {
            publishThread(thread);
          }
        }
      } else {
        removeProject(item.projectId);
      }
      return;
    }

    const dispatchSubjectRemove = (threadId: string, instanceId: string, sequence: number) => {
      const prev = threadsById.get(threadId);
      clearCachedRequestDetails(prev?.pendingRuntimeRequest?.id);
      threadsById.delete(threadId);
      adapterSequence += 1;
      companion.ingestSourceEvent({
        sourceId: T3_ENGINE_SOURCE_ID,
        epoch,
        sequence: adapterSequence,
        eventId: `engine-seq-${sequence}-${adapterSequence}`,
        kind: "subject.remove",
        subjectKey: {
          environmentId,
          kind: "agent-thread",
          providerId: providerAdmin.providerIdByInstanceId.get(instanceId) ?? inferProviderId(instanceId),
          providerInstanceId: instanceId,
          nativeId: threadId,
        },
      });
    };

    if (item.kind === "thread.removed") {
      const existing = threadsById.get(item.threadId);
      if (!existing) return;
      dispatchSubjectRemove(item.threadId, existing.providerInstanceId, item.sequence);
      return;
    }

    if (item.kind === "thread.updated") {
      if (
        item.location === "archive" ||
        item.thread.deletedAt !== null ||
        item.thread.archivedAt !== null
      ) {
        const existing = threadsById.get(item.thread.id);
        const instanceId = existing?.providerInstanceId ?? item.thread.providerInstanceId;
        dispatchSubjectRemove(item.thread.id, instanceId, item.sequence);
        return;
      }

      const previousThread = threadsById.get(item.thread.id);
      const previousRequestId = previousThread?.pendingRuntimeRequest?.id;
      const nextRequestId = item.thread.pendingRuntimeRequest?.id;
      if (previousRequestId && previousRequestId !== nextRequestId) {
        clearCachedRequestDetails(previousRequestId);
      }

      threadsById.set(item.thread.id, item.thread);
      scratchWorkspace.reconcileUpdatedThread(previousThread, item.thread);
      if (item.thread.pendingRuntimeRequest !== null) {
        resolvePendingRuntimeRequestDetails(
          item.thread.id,
          item.thread.pendingRuntimeRequest.id,
          item.thread.pendingRuntimeRequest.kind,
        );
      }
      publishThread(item.thread);
      void scratchWorkspace.refreshSettledFolderState(item.thread);
    }
  };

  const streamFiber = Effect.runFork(
    rpcClient["orchestration.subscribeShell"]({}).pipe(
      Stream.runForEach((item) => Effect.sync(() => handleStreamItem(item))),
      Effect.catchCause((cause) =>
        Effect.sync(() => {
          Effect.runSync(Deferred.fail(firstSnapshotReady, cause));
          if (!disposed) {
            companion.markSourceDisconnected(T3_ENGINE_SOURCE_ID, {
              diagnostic: "Engine shell subscription ended",
            });
          }
        }),
      ),
    ),
  );

  const providerStreamFiber = Effect.runFork(
    rpcClient["subscribeServerConfig"]({}).pipe(
      Stream.runForEach((event) => Effect.sync(() => {
        if (disposed) return;
        if (event.type === "snapshot" && event.config.scratchWorkspaceRoot) {
          scratchWorkspace.updateScratchRoot(event.config.scratchWorkspaceRoot);
        }
        providerAdmin.applyServerConfigEvent(event as any);
      })),
      Effect.catchCause(() => Effect.sync(() => {
        if (!disposed) companion.setEngineStatus({ diagnostic: "Provider status stream ended" });
      })),
    ),
  );

  const ensureProjectForCwd = async (
    cwd: string,
  ): Promise<{ readonly projectId: ProjectId; readonly title: string }> => {
    const dirCheck = resolveAndValidateWorkspaceDirectory(cwd);
    if (!dirCheck.ok) {
      throw new CompanionCommandError("capability_unavailable", dirCheck.error);
    }
    const normalizedCwd = dirCheck.path;
    await scratchWorkspace.assertNotScratchRoot(normalizedCwd);
    for (const existing of projectsById.values()) {
      if (NodePath.resolve(existing.workspaceRoot) === normalizedCwd) {
        projectIdByWorkspaceRoot.set(normalizedCwd, existing.id);
        return { projectId: existing.id, title: existing.title };
      }
    }
    const defaultTitle = sanitizeDisplayLabel(
      NodePath.basename(normalizedCwd) || "workspace",
      "workspace",
    );
    const cachedId = projectIdByWorkspaceRoot.get(normalizedCwd);
    if (cachedId) {
      return {
        projectId: cachedId,
        title: projectsById.get(cachedId)?.title ?? defaultTitle,
      };
    }
    const projectId = ProjectId.make(NodeCrypto.randomUUID());
    await Effect.runPromise(
      rpcClient["projects.mutate"]({
        type: "project.create",
        commandId: CommandId.make(NodeCrypto.randomUUID()),
        projectId,
        title: defaultTitle,
        workspaceRoot: normalizedCwd,
      }),
    );
    projectIdByWorkspaceRoot.set(normalizedCwd, projectId);
    return { projectId, title: defaultTitle };
  };

  const validatePendingRequestPreconditions = (
    input: { subjectKey: SubjectKey; requestId: string; turnId: string },
    action: "approve" | "answer",
  ): OrchestrationV2ThreadShell => {
    if (input.subjectKey.environmentId !== environmentId) {
      throw new CompanionCommandError(
        "identity_mismatch",
        `Target environment ${input.subjectKey.environmentId} does not match connected engine ${environmentId}.`,
      );
    }
    const thread = threadsById.get(input.subjectKey.nativeId);
    if (!thread) {
      throw new CompanionCommandError(
        "subject_not_found",
        `Thread ${input.subjectKey.nativeId} not found on connected engine.`,
      );
    }
    if (thread.providerInstanceId !== input.subjectKey.providerInstanceId) {
      throw new CompanionCommandError(
        "identity_mismatch",
        `Provider instance ${input.subjectKey.providerInstanceId} does not match thread instance ${thread.providerInstanceId}.`,
      );
    }
    if (
      !thread.pendingRuntimeRequest ||
      thread.pendingRuntimeRequest.id !== input.requestId
    ) {
      throw new CompanionCommandError(
        "expired_attention_handle",
        `Attention request ${input.requestId} is no longer pending on thread ${input.subjectKey.nativeId}.`,
      );
    }
    const kind = thread.pendingRuntimeRequest.kind;
    if (action === "approve") {
      if (!PERMISSION_REQUEST_KINDS.has(kind)) {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Attention request ${input.requestId} has kind '${kind}', expected a permission approval request.`,
        );
      }
    } else if (action === "answer") {
      if (kind !== "user_input") {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Attention request ${input.requestId} has kind '${kind}', expected a user_input question request.`,
        );
      }
    }
    const boundTurnId =
      (thread.pendingRuntimeRequest as any)?.turnId ?? thread.activeRunId ?? thread.latestRunId;
    if (!boundTurnId || input.turnId !== boundTurnId) {
      const actionDisplay = action === "approve" ? "Approval" : "Answer";
      throw new CompanionCommandError(
        "turn_mismatch",
        `${actionDisplay} turn mismatch: expected ${boundTurnId ?? "active turn"}, received ${input.turnId}.`,
      );
    }
    return thread;
  };

  const requireManagedThread = (subjectKey: SubjectKey): OrchestrationV2ThreadShell => {
    if (subjectKey.environmentId !== environmentId) {
      throw new CompanionCommandError(
        "identity_mismatch",
        `Target environment ${subjectKey.environmentId} does not match connected engine ${environmentId}.`,
      );
    }
    const thread = threadsById.get(subjectKey.nativeId);
    if (!thread) {
      throw new CompanionCommandError(
        "subject_not_found",
        `Thread ${subjectKey.nativeId} not found on connected engine.`,
      );
    }
    if (thread.archivedAt !== null || thread.deletedAt !== null) {
      throw new CompanionCommandError(
        "capability_unavailable",
        `Thread ${subjectKey.nativeId} is archived or deleted.`,
      );
    }
    return thread;
  };

  const dispatchUnsettle = async (threadId: string) => {
    await Effect.runPromise(
      rpcClient["orchestration.dispatchCommand"]({
        type: "thread.unsettle",
        commandId: CommandId.make(NodeCrypto.randomUUID()),
        threadId: ThreadId.make(threadId),
        reason: "user",
      }),
    );
  };

  type DispatchMode = Extract<OrchestrationV2Command, { type: "message.dispatch" }>["dispatchMode"];
  const userMessage = (text: string) => ({
    messageId: MessageId.make(NodeCrypto.randomUUID()),
    text,
    attachments: [],
  });
  const dispatchMessage = (threadId: ThreadId, text: string, dispatchMode: DispatchMode) =>
    Effect.runPromise(rpcClient["orchestration.dispatchCommand"]({
      type: "message.dispatch",
      createdBy: "user",
      creationSource: "server",
      commandId: CommandId.make(NodeCrypto.randomUUID()),
      threadId,
      ...userMessage(text),
      dispatchMode,
    }));

  const forkAndSwitchThread = async (input: {
    readonly sourceThread: OrchestrationV2ThreadShell;
    readonly title?: string;
    readonly switchSelection?: {
      readonly instanceId: ProviderInstanceId;
      readonly model: string;
      readonly options?: { id: string; value: string }[];
    };
  }): Promise<ThreadId> => {
    const targetThreadId = ThreadId.make(NodeCrypto.randomUUID());
    const forkTitle =
      typeof input.title === "string" && input.title.trim().length > 0
        ? sanitizeDisplayLabel(input.title, input.sourceThread.title)
        : undefined;
    try {
      await Effect.runPromise(
        rpcClient["orchestration.dispatchCommand"]({
          type: "thread.fork",
          createdBy: "user",
          creationSource: "server",
          commandId: CommandId.make(NodeCrypto.randomUUID()),
          sourceThreadId: input.sourceThread.id,
          targetThreadId,
          sourcePoint: { type: "latest_stable" },
          ...(forkTitle !== undefined ? { title: forkTitle } : {}),
        }),
      );
    } catch (err: any) {
      throw new CompanionCommandError(
        "capability_unavailable",
        `Failed to fork session: ${redactSecrets(err?.message || String(err))}`,
      );
    }

    if (input.switchSelection) {
      try {
        await Effect.runPromise(
          rpcClient["orchestration.dispatchCommand"]({
            type: "provider.switch",
            commandId: CommandId.make(NodeCrypto.randomUUID()),
            threadId: targetThreadId,
            modelSelection: input.switchSelection,
          }),
        );
      } catch (err: any) {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Failed to switch copied session account: ${redactSecrets(err?.message || String(err))}`,
        );
      }
    }

    return targetThreadId;
  };

  const unregisterHandlers = companion.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
    getScratchWorkspaceDir: () => scratchWorkspace.getScratchWorkspaceDir(),
    recheckProvider: async (instanceId) => {
      await providerAdmin.refreshProvider(instanceId);
    },
    start: async (input) => {
      scratchWorkspace.requireRoot();
      const { resolvedInstanceId, instanceId, effectiveProviderId } =
        providerAdmin.resolveValidatedProviderTarget({
          providerId: input.providerId,
          ...(input.providerInstanceId !== undefined ? { instanceId: input.providerInstanceId } : {}),
        });
      if (!providerAdmin.isKnownDriver(effectiveProviderId)) {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Unsupported provider "${effectiveProviderId}" for starting threads.`,
        );
      }
      providerAdmin.assertModelAvailable(resolvedInstanceId, input.model);
      const selection = await providerAdmin.resolveLaunchModel(effectiveProviderId, resolvedInstanceId, input);
      const modelSelection = { instanceId, ...selection };
      const isBlankMode = input.mode === "blank";
      const project: { projectId: ProjectId; title?: string } = isBlankMode
        ? await Effect.runPromise(rpcClient["projects.ensureScratch"]({}))
        : await ensureProjectForCwd(input.cwd ?? "");
      const { projectId } = project;
      if (isBlankMode) scratchWorkspace.registerScratchProject(projectId);
      const threadId = ThreadId.make(NodeCrypto.randomUUID());
      const fallbackTitle = isBlankMode ? "Blank session" : "New session";
      const explicitTitle =
        typeof input.title === "string" && input.title.trim().length > 0 ? input.title : undefined;
      const rawTitle =
        explicitTitle ?? (isBlankMode && input.prompt.trim().length > 0 ? input.prompt : undefined);
      const title = sanitizeDisplayLabel(rawTitle, fallbackTitle);
      const runtimeMode: RuntimeMode = input.runtimeMode ?? "approval-required";

      if (input.prompt.trim().length > 0) {
        const launch = await Effect.runPromise(
          rpcClient["orchestration.launchThread"]({
            commandId: CommandId.make(NodeCrypto.randomUUID()),
            creationSource: "server",
            threadId,
            projectId,
            title,
            modelSelection,
            runtimeMode,
            interactionMode: "default",
            workspaceStrategy: { type: "root" },
            // Scratch allocation can return a root-only thread. Never send a prompt until checked.
            ...(isBlankMode ? {} : { initialMessage: userMessage(input.prompt) }),
          }),
        );
        if (isBlankMode) {
          try {
            await scratchWorkspace.requireFolder(launch.projection.thread.worktreePath);
            await dispatchMessage(launch.threadId, input.prompt, { type: "start_immediately" });
          } catch (error) {
            await Effect.runPromise(rpcClient["orchestration.dispatchCommand"]({
              type: "thread.delete",
              commandId: CommandId.make(NodeCrypto.randomUUID()),
              threadId: launch.threadId,
              onlyIfUnused: true,
            })).catch(() => undefined);
            throw error;
          }
        }
      } else {
        await Effect.runPromise(
          rpcClient["orchestration.dispatchCommand"]({
            type: "thread.create",
            createdBy: "user",
            creationSource: "server",
            commandId: CommandId.make(NodeCrypto.randomUUID()),
            threadId,
            projectId,
            title,
            modelSelection,
            runtimeMode,
            interactionMode: "default",
            branch: null,
            worktreePath: null,
          }),
        );
      }

      providerAdmin.registerInstanceDriver(resolvedInstanceId, effectiveProviderId);

      return {
        subjectKey: {
          environmentId,
          kind: "agent-thread",
          providerId: effectiveProviderId,
          providerInstanceId: resolvedInstanceId,
          nativeId: threadId,
        },
        model: selection.model,
        ...(project.title ? { projectTitle: project.title } : {}),
      };
    },

    prompt: async (subjectKey, text, options) => {
      const thread = requireManagedThread(subjectKey);
      let recreatedScratchFolder = false;
      if (
        scratchWorkspace.isScratchProject(thread.projectId) &&
        (thread.settledOverride === "settled" ||
          scratchWorkspace.getFolderState(thread.id) === "cleaned")
      ) {
        const result = await scratchWorkspace.ensureFolderForResume(thread);
        recreatedScratchFolder = result.recreated;
      } else {
        await scratchWorkspace.checkThreadFolder(thread);
      }
      const dispatchMode =
        thread.activeRunId != null
          ? options?.deliveryMode === "queue"
            ? ({ type: "queue_after_active" } as const)
            : ({ type: "steer_active", targetRunId: thread.activeRunId } as const)
          : ({ type: "start_immediately" } as const);

      try {
        if (thread.settledOverride === "settled") {
          await dispatchUnsettle(subjectKey.nativeId);
        }
        await dispatchMessage(thread.id, text, dispatchMode);
        if (scratchWorkspace.isScratchProject(thread.projectId)) {
          scratchWorkspace.markFolderAfterResume(thread, recreatedScratchFolder);
        }
        return recreatedScratchFolder ? { recreatedScratchFolder: true } : undefined;
      } catch (err: any) {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Failed to dispatch prompt: ${err?.message || String(err)}`,
        );
      }
    },

    stop: async (subjectKey) => {
      requireManagedThread(subjectKey);
      try {
        await Effect.runPromise(
          rpcClient["orchestration.dispatchCommand"]({
            type: "thread.stop",
            commandId: CommandId.make(NodeCrypto.randomUUID()),
            threadId: ThreadId.make(subjectKey.nativeId),
            stopDelegatedTasks: true,
          }),
        );
      } catch (err: any) {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Failed to stop thread: ${err?.message || String(err)}`,
        );
      }
    },

    settle: async (subjectKey) => {
      requireManagedThread(subjectKey);
      try {
        await Effect.runPromise(
          rpcClient["orchestration.dispatchCommand"]({
            type: "thread.settle",
            commandId: CommandId.make(NodeCrypto.randomUUID()),
            threadId: ThreadId.make(subjectKey.nativeId),
          }),
        );
      } catch (err: any) {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Failed to archive thread: ${err?.message || String(err)}`,
        );
      }
    },

    unsettle: async (subjectKey) => {
      const thread = requireManagedThread(subjectKey);
      const managedScratch = scratchWorkspace.isManagedScratchThread(thread);
      const folderResult = managedScratch
        ? await scratchWorkspace.ensureFolderForResume(thread)
        : { recreated: false };
      try {
        await dispatchUnsettle(subjectKey.nativeId);
        if (managedScratch) {
          scratchWorkspace.markFolderAfterResume(thread, folderResult.recreated);
        }
        return folderResult.recreated ? { recreatedScratchFolder: true } : undefined;
      } catch (err: any) {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Failed to restore thread: ${err?.message || String(err)}`,
        );
      }
    },

    approve: async (input) => {
      validatePendingRequestPreconditions(input, "approve");
      try {
        await Effect.runPromise(
          rpcClient["orchestration.dispatchCommand"]({
            type: "runtime-request.respond",
            commandId: CommandId.make(NodeCrypto.randomUUID()),
            threadId: ThreadId.make(input.subjectKey.nativeId),
            requestId: RuntimeRequestId.make(input.requestId),
            decision: input.decision,
          }),
        );
      } catch (err: any) {
        throw new CompanionCommandError(
          "expired_attention_handle",
          `Runtime request failed to resolve: ${err?.message || String(err)}`,
        );
      }
    },

    answer: async (input) => {
      validatePendingRequestPreconditions(input, "answer");
      let effectiveQuestionId = input.questionId;
      let effectiveAnswers = input.answers;
      const answerKeys = effectiveAnswers ? Object.keys(effectiveAnswers) : [];
      const isGenericFallbackAnswer =
        effectiveQuestionId === undefined &&
        (effectiveAnswers === undefined ||
          (answerKeys.length === 1 && answerKeys[0] === "answer"));
      if (isGenericFallbackAnswer) {
        if (!questionsByRequestId.has(input.requestId)) {
          await resolvePendingRuntimeRequestDetails(
            input.subjectKey.nativeId,
            input.requestId,
            "user_input",
          );
        }
        const questions = questionsByRequestId.get(input.requestId);
        const firstQuestionId = questions?.[0]?.id;
        if (
          typeof firstQuestionId === "string" &&
          firstQuestionId.trim() !== "" &&
          !questions?.some((q) => q?.id === "answer")
        ) {
          effectiveQuestionId = firstQuestionId;
          if (effectiveAnswers !== undefined) {
            effectiveAnswers = { [firstQuestionId]: effectiveAnswers["answer"] };
          }
        }
      }
      try {
        await Effect.runPromise(
          rpcClient["orchestration.dispatchCommand"]({
            type: "runtime-request.respond",
            commandId: CommandId.make(NodeCrypto.randomUUID()),
            threadId: ThreadId.make(input.subjectKey.nativeId),
            requestId: RuntimeRequestId.make(input.requestId),
            decision: "accept",
            answers: normalizeAnswerMap(input.text, effectiveQuestionId, effectiveAnswers),
          }),
        );
      } catch (err: any) {
        throw new CompanionCommandError(
          "expired_attention_handle",
          `Runtime request failed to resolve: ${err?.message || String(err)}`,
        );
      }
    },

    resume: async (input) => {
      const thread = requireManagedThread(input.subjectKey);
      const folderResult = scratchWorkspace.isScratchProject(thread.projectId)
        ? await scratchWorkspace.ensureFolderForResume(thread)
        : (await scratchWorkspace.checkThreadFolder(thread), { recreated: false });
      try {
        if (thread.settledOverride === "settled") {
          await dispatchUnsettle(input.subjectKey.nativeId);
        }
        await dispatchMessage(thread.id, input.prompt ?? "Continue", { type: "start_immediately" });
        if (scratchWorkspace.isScratchProject(thread.projectId)) {
          scratchWorkspace.markFolderAfterResume(thread, folderResult.recreated);
        }
        return folderResult.recreated ? { recreatedScratchFolder: true } : undefined;
      } catch (err: any) {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Failed to resume thread: ${err?.message || String(err)}`,
        );
      }
    },

    runScratchCleanup: async (policy) => scratchWorkspace.runCleanupPass(policy),

    configureProvider: providerAdmin.configureProvider,
    mutateProviderInstance: providerAdmin.mutateProviderInstance,
    authStart: providerAdmin.authStart,
    authRespond: providerAdmin.authRespond,
    authCancel: providerAdmin.authCancel,
    authLogout: providerAdmin.authLogout,

    promote: async (input) => {
      const thread = requireManagedThread(input.subjectKey);
      return scratchWorkspace.promoteThread({
        thread,
        ...(input.name !== undefined ? { name: input.name } : {}),
        ...(input.destinationDir !== undefined ? { destinationDir: input.destinationDir } : {}),
      });
    },

    getHistory: async (input) => {
      const thread = requireManagedThread(input.subjectKey);
      if (thread.archivedAt !== null || thread.deletedAt !== null) {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Thread ${input.subjectKey.nativeId} is archived or deleted.`,
        );
      }

      const headers = {
        authorization: `Bearer ${bearerToken}`,
        [ORCHESTRATION_PROTOCOL_HEADER]: String(ORCHESTRATION_PROTOCOL_VERSION),
      };
      const encodedThreadId = encodeURIComponent(thread.id);
      const subjectId = formatSubjectKey(input.subjectKey);

      const fetchHistoryJson = async <T>(
        endpointUrl: string,
        label: string,
        invalidCursorStatus = false,
      ): Promise<T> => {
        let response: Response;
        try {
          response = await fetch(endpointUrl, { headers });
        } catch (err: any) {
          throw new CompanionCommandError(
            "engine_unavailable",
            `Failed to query ${label}: ${err?.message || String(err)}`,
          );
        }
        if (response.status === 404) {
          throw new CompanionCommandError(
            "subject_not_found",
            `Thread ${input.subjectKey.nativeId} not found on engine.`,
          );
        }
        if (invalidCursorStatus && response.status === 400) {
          throw new CompanionCommandError(
            "capability_unavailable",
            `Invalid history cursor for thread ${input.subjectKey.nativeId}.`,
          );
        }
        if (!response.ok) {
          throw new CompanionCommandError(
            "engine_unavailable",
            `Engine ${label} returned status ${response.status}.`,
          );
        }
        return (await response.json()) as T;
      };

      const workspaceDir = workspaceForThread(thread);

      if (input.cursor) {
        const payload = await fetchHistoryJson<{
          items?: ReadonlyArray<any>;
          nextCursor?: string | null;
          hasMoreHistory?: boolean;
        }>(
          `${origin}/api/orchestration/threads/${encodedThreadId}/history?cursor=${encodeURIComponent(input.cursor)}`,
          "thread history",
          true,
        );
        const entries = mapTurnItemsToHistoryEntries({
          items: payload.items ?? [],
          runtimeRequests: [],
          pendingRequestId: thread.pendingRuntimeRequest?.id,
          workspaceDir,
        });
        return {
          subjectId,
          entries,
          nextCursor: payload.nextCursor ?? null,
          hasMore: Boolean(payload.hasMoreHistory),
        };
      }

      const payload = await fetchHistoryJson<{
        projection?: {
          visibleTurnItems?: ReadonlyArray<any>;
          turnItems?: ReadonlyArray<any>;
          runtimeRequests?: ReadonlyArray<any>;
        };
        historyCursor?: string | null;
        hasMoreHistory?: boolean;
      }>(
        `${origin}/api/orchestration/threads/${encodedThreadId}/bounded`,
        "bounded thread projection",
      );
      const rawItems = payload.projection?.visibleTurnItems ?? payload.projection?.turnItems ?? [];
      const entries = mapTurnItemsToHistoryEntries({
        items: rawItems,
        runtimeRequests: payload.projection?.runtimeRequests ?? [],
        pendingRequestId: thread.pendingRuntimeRequest?.id,
        workspaceDir,
      });
      return {
        subjectId,
        entries,
        nextCursor: payload.historyCursor ?? null,
        hasMore: Boolean(payload.hasMoreHistory),
      };
    },

    getDetail: async (input) => {
      const thread = requireManagedThread(input.subjectKey);
      const subjectId = formatSubjectKey(input.subjectKey);
      const workspaceDir = workspaceForThread(thread);
      const threadId = ThreadId.make(thread.id);

      let projection: any;
      try {
        projection = await Effect.runPromise(
          rpcClient["orchestration.getThreadProjection"]({ threadId }),
        );
      } catch (err: any) {
        throw new CompanionCommandError(
          "engine_unavailable",
          `Failed to load inspection details: ${redactSecrets(err?.message || String(err))}`,
        );
      }

      const rawItems: any[] = [
        ...(Array.isArray(projection?.visibleTurnItems) ? projection.visibleTurnItems : []),
        ...(Array.isArray(projection?.turnItems) ? projection.turnItems : []),
      ];

      // Fetch un-omitted item body when an explicit itemId is requested (e.g. older page or omitted command output)
      if (input.itemId) {
        try {
          const fetched: any = await Effect.runPromise(
            rpcClient["orchestration.getTurnItem"]({
              threadId,
              itemId: TurnItemId.make(input.itemId),
            }),
          );
          if (fetched?.item) {
            rawItems.unshift(fetched.item);
          }
        } catch {
          /* Fallback to items already present in projection */
        }
      }

      // Deduplicate by item id, preserving earliest (freshest / full getTurnItem) entry
      const seenItemIds = new Set<string>();
      const dedupedItems: any[] = [];
      for (const rawRow of rawItems) {
        const inner = unwrapTurnItem(rawRow);
        if (!inner || typeof inner !== "object") continue;
        const keyId = String(rawRow?.sourceItemId ?? inner.id ?? "");
        if (keyId && seenItemIds.has(keyId)) continue;
        if (keyId) seenItemIds.add(keyId);
        dedupedItems.push(rawRow);
      }

      let fallbackDiff: string | undefined;
      const checkpoints: any[] = Array.isArray(projection?.checkpoints) ? projection.checkpoints : [];
      const diffQuery = resolveCheckpointDiffQuery({
        checkpoints,
        items: dedupedItems,
        ...(input.itemId !== undefined ? { itemId: input.itemId } : {}),
        ...(input.requestId !== undefined ? { requestId: input.requestId } : {}),
        ...(input.turnId !== undefined ? { turnId: input.turnId } : {}),
      });
      if (diffQuery !== null) {
        try {
          const diffResult: any =
            diffQuery.kind === "turn"
              ? await Effect.runPromise(
                  rpcClient["orchestration.getTurnDiff"]({
                    threadId,
                    fromTurnCount: diffQuery.fromTurnCount,
                    toTurnCount: diffQuery.toTurnCount,
                  }),
                )
              : await Effect.runPromise(
                  rpcClient["orchestration.getFullThreadDiff"]({
                    threadId,
                    toTurnCount: diffQuery.toTurnCount,
                  }),
                );
          if (typeof diffResult?.diff === "string" && diffResult.diff.trim().length > 0) {
            fallbackDiff = diffResult.diff;
          }
        } catch {
          /* Checkpoint diff unavailable (e.g. non-git workspace); fall back to inline item diffs */
        }
      }

      const detail = extractThreadInspectionDetail({
        subjectId,
        items: dedupedItems,
        workspaceDir,
        ...(input.itemId !== undefined ? { itemId: input.itemId } : {}),
        ...(input.requestId !== undefined ? { requestId: input.requestId } : {}),
        ...(input.turnId !== undefined ? { turnId: input.turnId } : {}),
        ...(fallbackDiff !== undefined ? { fallbackDiff } : {}),
      });
      if (!detail) {
        throw new CompanionCommandError(
          "capability_unavailable",
          "Requested inspection target was not found.",
        );
      }
      return detail;
    },

    resolveWorkspaceDir: async (subjectKey) => {
      const thread = requireManagedThread(subjectKey);
      await scratchWorkspace.checkThreadFolder(thread);
      return workspaceForThread(thread);
    },

    fork: async (input) => {
      const sourceThread = requireManagedThread(input.subjectKey);
      await scratchWorkspace.checkThreadFolder(sourceThread);
      const requestedInstance = input.providerInstanceId?.trim() || "";
      const requestedProvider = input.providerId?.trim() || "";
      let targetProviderId = input.subjectKey.providerId;
      let targetInstanceId = input.subjectKey.providerInstanceId;
      let switchSelection:
        | { readonly instanceId: ProviderInstanceId; readonly model: string }
        | undefined;

      // Validate target provider/instance BEFORE dispatching thread.fork so invalid requests never leave orphaned threads.
      if (requestedInstance !== "" || requestedProvider !== "") {
        const resolved = providerAdmin.resolveValidatedProviderTarget({
          providerId: requestedProvider || targetProviderId,
          ...(requestedInstance !== "" ? { instanceId: requestedInstance } : {}),
          validateRequestedProvider: requestedProvider !== "",
        });
        targetProviderId = resolved.effectiveProviderId;
        targetInstanceId = resolved.resolvedInstanceId;

        if (String(sourceThread.providerInstanceId) !== String(resolved.instanceId)) {
          switchSelection = {
            instanceId: resolved.instanceId,
            model: providerAdmin.resolveModel({
              providerId: targetProviderId,
              instanceId: resolved.resolvedInstanceId,
            }),
          };
        }
      }

      const targetThreadId = await forkAndSwitchThread({
        sourceThread,
        ...(input.title !== undefined ? { title: input.title } : {}),
        ...(switchSelection !== undefined ? { switchSelection } : {}),
      });

      return {
        environmentId,
        kind: "agent-thread",
        providerId: targetProviderId,
        providerInstanceId: targetInstanceId,
        nativeId: String(targetThreadId),
      };
    },

    handoff: async (input) => {
      const sourceThread = requireManagedThread(input.subjectKey);
      await scratchWorkspace.checkThreadFolder(sourceThread);
      const trimmedPrompt = input.prompt.trim();
      const requestedInstance = input.providerInstanceId.trim();
      const requestedProvider = input.providerId?.trim() || "";

      // Validate target provider, instance, and model BEFORE dispatching thread.fork so stale targets never leave orphaned threads.
      const resolved = providerAdmin.resolveValidatedProviderTarget({
        providerId: requestedProvider || input.subjectKey.providerId,
        instanceId: requestedInstance,
        validateRequestedProvider: requestedProvider !== "",
      });
      const targetProviderId = resolved.effectiveProviderId;
      const targetInstanceId = resolved.resolvedInstanceId;

      const requestedModel = input.model?.trim();
      const requestedThinking = input.thinking?.trim();
      providerAdmin.assertModelAvailable(targetInstanceId, requestedModel);

      const launchModel = await providerAdmin.resolveLaunchModel(
        targetProviderId,
        targetInstanceId,
        {
          ...(requestedModel ? { model: requestedModel } : {}),
          ...(requestedThinking ? { thinking: requestedThinking } : {}),
        },
      );
      const switchSelection = {
        instanceId: resolved.instanceId,
        ...launchModel,
      };

      // Steps 1 & 2: Fork with history, then switch the copy to the validated destination account and model
      const targetThreadId = await forkAndSwitchThread({
        sourceThread,
        switchSelection,
      });

      // Step 3: Send once to the switched copy (no retries, no silent rerouting)
      try {
        await dispatchMessage(targetThreadId, trimmedPrompt, { type: "start_immediately" });
      } catch (err: any) {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Failed to send message to copied session: ${redactSecrets(err?.message || String(err))}`,
        );
      }

      return {
        environmentId,
        kind: "agent-thread",
        providerId: targetProviderId,
        providerInstanceId: targetInstanceId,
        nativeId: String(targetThreadId),
      };
    },
  });

  try {
    await Effect.runPromise(Deferred.await(firstSnapshotReady));
  } catch (error) {
    disposed = true;
    scratchWorkspace.dispose();
    unregisterHandlers();
    providerAdmin.dispose();
    await Effect.runPromise(Fiber.interrupt(providerStreamFiber));
    await Effect.runPromise(Fiber.interrupt(streamFiber));
    await rpcConnection.close();
    await endpoint.stopManagedServer();
    throw error;
  }

  scratchWorkspace.startCleanupScheduler({
    ...(options.scratchCleanupIntervalMs !== undefined
      ? { intervalMs: options.scratchCleanupIntervalMs }
      : {}),
    getPolicy: () => companion.getSettings().scratchCleanup ?? DEFAULT_SCRATCH_CLEANUP_SETTINGS,
  });

  return {
    companion,
    engineEndpoint: origin,
    environmentId,
    async dispose() {
      if (disposed) return;
      disposed = true;
      scratchWorkspace.dispose();
      unregisterHandlers();
      providerAdmin.dispose();
      await Effect.runPromise(Fiber.interrupt(providerStreamFiber));
      await Effect.runPromise(Fiber.interrupt(streamFiber));
      await rpcConnection.close();
      await endpoint.stopManagedServer();
      await companion.dispose();
    },
  };
}
