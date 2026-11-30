import { CardShadowOptions } from './Constants';

export const THEME_KEY: string = 'darkMode';

export interface ThemePalette {
  bgPage: string;
  bgCard: string;
  bgInput: string;
  textPrimary: string;
  textSecondary: string;
  textMuted: string;
  border: string;
  primary: string;
  primaryLight: string;
  userBubbleBg: string;
  dangerBg: string;
  successBg: string;
  warningBg: string;
}

const LIGHT_PALETTE: ThemePalette = {
  bgPage: '#F3F5F9',
  bgCard: '#FFFFFF',
  bgInput: '#F1F5F9',
  textPrimary: '#0F172A',
  textSecondary: '#475569',
  textMuted: '#94A3B8',
  border: '#E2E8F0',
  primary: '#0A59F7',
  primaryLight: '#EBF2FF',
  userBubbleBg: '#EEF4FF',
  dangerBg: '#FEE2E2',
  successBg: '#DCFCE7',
  warningBg: '#FEF3C7'
};

const DARK_PALETTE: ThemePalette = {
  bgPage: '#0B1220',
  bgCard: '#162033',
  bgInput: '#1E293B',
  textPrimary: '#F1F5F9',
  textSecondary: '#CBD5E1',
  textMuted: '#64748B',
  border: '#273449',
  primary: '#3B82F6',
  primaryLight: '#1E3A5F',
  userBubbleBg: '#1B2E4B',
  dangerBg: '#451A1A',
  successBg: '#143824',
  warningBg: '#422B0D'
};

export function getPalette(isDark: boolean): ThemePalette {
  return isDark ? DARK_PALETTE : LIGHT_PALETTE;
}

export function getCardShadow(isDark: boolean): CardShadowOptions {
  return {
    radius: isDark ? 6 : 10,
    color: isDark ? '#33000000' : '#0D0F172A',
    offsetX: 0,
    offsetY: 2
  };
}
