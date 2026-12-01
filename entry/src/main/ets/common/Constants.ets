export class AppColors {
  static readonly PRIMARY: string = '#0A59F7';
  static readonly PRIMARY_LIGHT: string = '#EBF2FF';
  static readonly CYAN: string = '#0284C7';
  static readonly BG_PAGE: string = '#F3F5F9';
  static readonly BG_CARD: string = '#FFFFFF';
  static readonly BG_TERMINAL: string = '#0F172A';
  static readonly BG_TERMINAL_BAR: string = '#1E293B';
  static readonly TEXT_PRIMARY: string = '#0F172A';
  static readonly TEXT_SECONDARY: string = '#475569';
  static readonly TEXT_MUTED: string = '#94A3B8';
  static readonly TEXT_TERMINAL: string = '#E2E8F0';
  static readonly TEXT_TERMINAL_CYAN: string = '#38BDF8';
  static readonly TEXT_TERMINAL_GREEN: string = '#4ADE80';
  static readonly SUCCESS: string = '#16A34A';
  static readonly SUCCESS_BG: string = '#DCFCE7';
  static readonly WARNING: string = '#D97706';
  static readonly WARNING_BG: string = '#FEF3C7';
  static readonly DANGER: string = '#DC2626';
  static readonly DANGER_BG: string = '#FEE2E2';
  static readonly BORDER: string = '#E2E8F0';
}

export class Routes {
  static readonly INDEX: string = 'pages/Index';
  static readonly TERMINAL: string = 'pages/host/TerminalPage';
  static readonly SFTP: string = 'pages/host/SftpPage';
  static readonly SSH_SECURITY: string = 'pages/host/SshSecurityPage';
  static readonly MODEL_CONFIG: string = 'pages/agent/ModelConfigPage';
  static readonly SNIPPET_DETAIL: string = 'pages/snippet/SnippetDetailPage';
  static readonly GLOBAL_SEARCH: string = 'pages/snippet/GlobalSearchPage';
  static readonly NET_PROBE: string = 'pages/tools/NetProbePage';
  static readonly OPS_CALC: string = 'pages/tools/OpsCalcPage';
  static readonly ABOUT: string = 'pages/profile/AboutPage';
}

export class ProjectMeta {
  static readonly APP_NAME: string = 'OpsPocket';
  static readonly GITHUB_USER: string = '1738348785';
  static readonly GITHUB_URL: string = 'https://github.com/1738348785';
  static readonly REPO_URL: string = 'https://github.com/1738348785/OpsPocket';
}

export interface TerminalRouteParams {
  hostId?: number;
  hostMode?: 'local' | 'sandbox' | 'ssh';
  initialCommand?: string;
  autoExecute?: boolean;
  diagnoseFilePath?: string;
  diagnoseContent?: string;
}

export interface CardShadowOptions {
  radius: number;
  color: string;
  offsetX: number;
  offsetY: number;
}

export const CARD_SHADOW: CardShadowOptions = {
  radius: 10,
  color: '#0D0F172A',
  offsetX: 0,
  offsetY: 2
};

export interface SftpRouteParams {
  hostId?: number;
  hostMode?: 'local' | 'sandbox' | 'ssh';
}

export interface SnippetRouteParams {
  id?: number;
  kind?: string;
}

export interface ProbeRouteParams {
  host?: string;
  port?: number;
}

export interface CalcRouteParams {
  tab?: number;
}

export const HOST_GROUPS: string[] = ['全部', '本机终端', '仿真沙箱', '云服务器', '实验室'];
export const SNIPPET_CATEGORIES: string[] = ['全部', 'Linux', 'Docker', 'Git', 'Nginx', 'ArkTS'];
export const QUICK_COMMANDS: string[] = [
  'ls -la',
  'df -h',
  'free -m',
  'ps aux',
  'ss -tulpn',
  'docker ps',
  'systemctl status nginx',
  'cat /var/log/nginx/error.log',
  'uname -a',
  'clear'
];
export const LOCAL_QUICK_COMMANDS: string[] = [
  'netcheck',
  'ping 223.5.5.5',
  'dns github.com',
  'tls github.com:443',
  'curl -Iv https://www.baidu.com',
  'scan 127.0.0.1 22,80,443,8080',
  'ifconfig',
  'sysinfo',
  'ls -la',
  'clear'
];

export const DANGEROUS_PATTERNS: string[] = [
  'rm -rf',
  'rm -fr',
  'mkfs',
  'dd if=',
  'shutdown',
  'reboot',
  'poweroff',
  'halt',
  'chmod -r 777 /',
  ':(){',
  '> /dev/sd',
  'kill -9 -1'
];

export const PAGE_SIZE: number = 6;
