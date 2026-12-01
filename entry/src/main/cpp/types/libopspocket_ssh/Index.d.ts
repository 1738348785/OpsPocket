export interface NativeHostConfig {
  host: string;
  port: number;
  username: string;
  authType: string;
  password: string;
  privateKey: string;
  knownHostsPath: string;
  strictHostKey?: boolean;
}

export interface NativeShellCallbacks {
  onOutput: (text: string) => void;
  onStatus: (connected: boolean, label: string) => void;
  onError: (message: string) => void;
}

export interface NativeSftpEntry {
  name: string;
  path: string;
  isDir: boolean;
  size: number;
  permissions: string;
  modifiedAt: number;
}

export interface NativeProbeResult {
  ok: boolean;
  latencyMs: number;
  fingerprint: string;
  message: string;
}

export const openShell: (
  config: NativeHostConfig,
  cols: number,
  rows: number,
  callbacks: NativeShellCallbacks
) => number;

export const writeShell: (sessionId: number, data: string) => boolean;
export const resizeShell: (sessionId: number, cols: number, rows: number) => boolean;
export const closeShell: (sessionId: number) => void;

export const probeSsh: (config: NativeHostConfig) => Promise<NativeProbeResult>;

export const sftpListDir: (config: NativeHostConfig, dirPath: string) => Promise<NativeSftpEntry[]>;
export const sftpReadFile: (config: NativeHostConfig, filePath: string) => Promise<string>;
export const sftpWriteFile: (config: NativeHostConfig, filePath: string, content: string) => Promise<void>;
export const sftpMkdir: (config: NativeHostConfig, dirPath: string) => Promise<void>;
export const sftpRename: (config: NativeHostConfig, oldPath: string, newPath: string) => Promise<void>;
export const sftpChmod: (config: NativeHostConfig, filePath: string, octalMode: string) => Promise<void>;
export const sftpDelete: (config: NativeHostConfig, targetPath: string) => Promise<void>;
export const sftpDownloadToFd: (config: NativeHostConfig, remotePath: string, localFd: number) => Promise<number>;
export const sftpUploadFromFd: (config: NativeHostConfig, localFd: number, remotePath: string) => Promise<number>;

export const removeKnownHost: (knownHostsPath: string, host: string, port: number) => boolean;
export const clearKnownHosts: (knownHostsPath: string) => boolean;
