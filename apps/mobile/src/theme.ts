// Native theme derived from the Phase 01 platform-neutral token contract shared with the Web PWA.
import { egvoxTokens } from '../../../packages/design-system/tokens';

const px = (value: string) => Number.parseFloat(value);
export const colors = {
  brand: egvoxTokens.brand.teal700,
  brandHover: egvoxTokens.brand.teal600,
  accent: egvoxTokens.brand.orange600,
  canvas: egvoxTokens.neutral[100],
  surface: egvoxTokens.neutral[0],
  subtle: egvoxTokens.neutral[200],
  border: egvoxTokens.neutral[300],
  text: egvoxTokens.neutral[950],
  textSecondary: egvoxTokens.neutral[700],
  textMuted: egvoxTokens.neutral[500],
  success: egvoxTokens.semantic.light.success,
  warning: egvoxTokens.semantic.light.warning,
  danger: egvoxTokens.semantic.light.danger,
};
export const space = { 1: px(egvoxTokens.spacing[1]), 2: px(egvoxTokens.spacing[2]), 3: px(egvoxTokens.spacing[3]), 4: px(egvoxTokens.spacing[4]), 5: px(egvoxTokens.spacing[5]), 6: px(egvoxTokens.spacing[6]) };
export const radius = { card: 16, control: 12, pill: 8 };
export const font = { xs: 12, sm: 14, base: 16, lg: 18, xl: 20, xxl: 24 };
