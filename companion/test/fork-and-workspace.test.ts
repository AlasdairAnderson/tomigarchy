import * as FS from "node:fs/promises";
import * as OS from "node:os";
import * as Path from "node:path";

import { describe, expect, it } from "vite-plus/test";

import { createCompanion, formatSubjectKey } from "../src/companion.ts";
import { decodeForkRequest } from "../src/cli.ts";
import type { SubjectCapability, SubjectKey } from "../src/types.ts";

describe("Issue #67: fork dispatch, workspace resolution, and strict SubjectCapability boundary", () => {
  const sourceKey: SubjectKey = {
    environmentId: "env-local",
    kind: "agent-thread",
    providerId: "codex",
    providerInstanceId: "codex:main",
    nativeId: "thread-1",
  };

  it("resolves verified workspace directory without adding launcher capabilities to SubjectCapability", async () => {
    const tmpDir = await FS.mkdtemp(Path.join(OS.tmpdir(), "tomigarchy-ws-"));
    try {
      const companion = createCompanion({});
      companion.setEngineStatus({ connected: true });
      companion.registerSourceHandlers("t3-engine", {
        resolveWorkspaceDir: async () => tmpDir,
      });
      companion.ingestSourceSnapshot({
        sourceId: "t3-engine",
        epoch: 1,
        sequence: 1,
        subjects: [
          {
            key: sourceKey,
            coverage: "managed",
            freshness: "current",
            execution: "running",
            attention: [],
            capabilities: ["prompt", "stop"],
            title: "Active chat",
            workspaceLabel: "my-repo",
          },
        ],
      });

      const resolved = await companion.getWorkspaceDir({ subjectKey: sourceKey });
      expect(resolved.subjectId).toBe(formatSubjectKey(sourceKey));
      expect(resolved.workspaceDir).toBe(await FS.realpath(tmpDir));

      const snapshot = companion.getSnapshot();
      const subject = snapshot.subjects[0]!;
      // Snapshot must never leak raw filesystem paths or add desktop launcher capabilities
      expect(JSON.stringify(snapshot)).not.toContain(tmpDir);
      const allowedCaps: ReadonlyArray<SubjectCapability> = [
        "acknowledge",
        "prompt",
        "stop",
        "approve",
        "answer",
        "start",
        "resume",
      ];
      for (const cap of subject.capabilities) {
        expect(allowedCaps).toContain(cap);
      }

      await companion.dispose();
    } finally {
      await FS.rm(tmpDir, { recursive: true, force: true });
    }
  });

  it("dispatches fork to a target account through the daemon and decodes fork CLI/socket requests", async () => {
    const companion = createCompanion({});
    companion.setEngineStatus({ connected: true });
    let capturedForkInput: any = null;
    companion.registerSourceHandlers("t3-engine", {
      fork: async (input) => {
        capturedForkInput = input;
        return {
          environmentId: "env-local",
          kind: "agent-thread",
          providerId: input.providerId ?? "claudeAgent",
          providerInstanceId: input.providerInstanceId ?? "claude:work",
          nativeId: "thread-forked-1",
        };
      },
    });
    companion.ingestSourceSnapshot({
      sourceId: "t3-engine",
      epoch: 1,
      sequence: 1,
      subjects: [
        {
          key: sourceKey,
          coverage: "managed",
          freshness: "current",
          execution: "running",
          attention: [],
          capabilities: ["prompt", "stop"],
          title: "Forkable chat",
          workspaceLabel: "my-repo",
        },
      ],
    });

    const decoded = decodeForkRequest({
      subjectId: formatSubjectKey(sourceKey),
      instanceId: "claude:work",
      providerId: "claudeAgent",
      title: "Forked branch",
    });
    expect(decoded.providerInstanceId).toBe("claude:work");
    expect(decoded.providerId).toBe("claudeAgent");
    expect(decoded.title).toBe("Forked branch");

    const result = await companion.dispatch({
      type: "fork",
      subjectKey: decoded.subjectKey,
      ...(decoded.providerId !== undefined ? { providerId: decoded.providerId } : {}),
      ...(decoded.providerInstanceId !== undefined
        ? { providerInstanceId: decoded.providerInstanceId }
        : {}),
      ...(decoded.title !== undefined ? { title: decoded.title } : {}),
    });

    const expectedForkedKey: SubjectKey = {
      environmentId: "env-local",
      kind: "agent-thread",
      providerId: "claudeAgent",
      providerInstanceId: "claude:work",
      nativeId: "thread-forked-1",
    };
    expect(result).toEqual({
      type: "forked",
      subjectId: formatSubjectKey(expectedForkedKey),
      subjectKey: expectedForkedKey,
    });
    expect(capturedForkInput).toMatchObject({
      subjectKey: sourceKey,
      providerId: "claudeAgent",
      providerInstanceId: "claude:work",
      title: "Forked branch",
    });

    await companion.dispose();
  });

  it("rejects fork when the engine is disconnected or the subject is stale", async () => {
    const companion = createCompanion({});
    companion.setEngineStatus({ connected: true });
    companion.registerSourceHandlers("t3-engine", {
      fork: async () => sourceKey,
    });
    companion.ingestSourceSnapshot({
      sourceId: "t3-engine",
      epoch: 1,
      sequence: 1,
      subjects: [
        {
          key: sourceKey,
          coverage: "managed",
          freshness: "stale",
          execution: "running",
          attention: [],
          capabilities: ["prompt", "stop"],
          title: "Stale chat",
          workspaceLabel: "my-repo",
        },
      ],
    });

    await expect(
      companion.dispatch({ type: "fork", subjectKey: sourceKey }),
    ).rejects.toMatchObject({ code: "capability_unavailable" });

    companion.setEngineStatus({ connected: false });
    await expect(
      companion.dispatch({ type: "fork", subjectKey: sourceKey }),
    ).rejects.toMatchObject({ code: "engine_unavailable" });

    await companion.dispose();
  });
});
