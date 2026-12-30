export {
  DEFAULT_SCRATCH_CLEANUP_INTERVAL_MS,
  DEFAULT_SCRATCH_CLEANUP_SETTINGS,
  evaluateAndCleanScratchFolders,
  isDefaultScratchCleanupSettings,
  normalizeScratchCleanupSettings,
  recreateCleanedScratchFolder,
  type EvaluateScratchCleanupInput,
  type ScratchCleanupProjectInfo,
  type ScratchCleanupRemovedEvent,
  type ScratchCleanupThreadCandidate,
} from "./scratchWorkspace.ts";
