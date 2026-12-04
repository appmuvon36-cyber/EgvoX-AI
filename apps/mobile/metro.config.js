// Monorepo-aware Metro config: the app consumes the shared platform-neutral design tokens in packages/design-system.
const path = require('path');
const { getDefaultConfig } = require('expo/metro-config');

const projectRoot = __dirname;
const workspaceRoot = path.resolve(projectRoot, '../..');
const config = getDefaultConfig(projectRoot);
config.watchFolders = [path.join(workspaceRoot, 'packages/design-system'), path.join(workspaceRoot, 'packages/i18n'), path.join(workspaceRoot, 'packages/security')];
config.resolver.nodeModulesPaths = [path.join(projectRoot, 'node_modules')];
module.exports = config;
