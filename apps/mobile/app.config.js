// Release wiring (Phase 21): the EAS project and owner come from the build environment so that no account
// identifiers are hard-coded. Set EAS_PROJECT_ID (and optionally EAS_OWNER) in EAS/CI, or run `eas init` once.
module.exports = ({ config }) => {
  const projectId = process.env.EAS_PROJECT_ID || config.extra?.eas?.projectId || undefined;
  return {
    ...config,
    ...(process.env.EAS_OWNER ? { owner: process.env.EAS_OWNER } : {}),
    extra: { ...config.extra, eas: { ...(config.extra?.eas || {}), ...(projectId ? { projectId } : {}) } },
    ...(projectId ? { updates: { url: `https://u.expo.dev/${projectId}` } } : {}),
  };
};
