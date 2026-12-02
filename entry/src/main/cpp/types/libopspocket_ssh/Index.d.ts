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

export interface NativeSftpListResult {
  resolvedPath: string;
  entries: NativeSftpEntry[];
}

export interface NativeProbeResult {
  ok: boolean;
  latencyMs: number;
  fingerprint: string;
  message: string;
}

export interface NativeExecResult {
  ok: boolean;
  exitCode: number;
  stdout: string;
  stderr: string;
  durationMs: number;
  error: string;
}

export interface NativeKnownHostEntry {
  target: string;
  host: string;
  port: number;
  keyType: string;
  fingerprint: string;
}

export interface NativeKeypairResult {
  ok: boolean;
  privateKeyPem: string;
  publicKeyOpenSsh: string;
  fingerprint: string;
  error: string;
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
export const sshExec: (config: NativeHostConfig, command: string, timeoutMs?: number) => Promise<NativeExecResult>;

export const sftpListDir: (config: NativeHostConfig, dirPath: string) => Promise<NativeSftpEntry[]>;
export const sftpListDirResolved: (config: NativeHostConfig, dirPath: string) => Promise<NativeSftpListResult>;
export const sftpReadFile: (config: NativeHostConfig, filePath: string) => Promise<string>;
export const sftpWriteFile: (config: NativeHostConfig, filePath: string, content: string) => Promise<void>;
export const sftpMkdir: (config: NativeHostConfig, dirPath: string) => Promise<void>;
export const sftpRename: (config: NativeHostConfig, oldPath: string, newPath: string) => Promise<void>;
export const sftpChmod: (config: NativeHostConfig, filePath: string, octalMode: string) => Promise<void>;
export const sftpDelete: (config: NativeHostConfig, targetPath: string) => Promise<void>;
export const sftpDownloadToFd: (config: NativeHostConfig, remotePath: string, localFd: number) => Promise<number>;
export const sftpUploadFromFd: (config: NativeHostConfig, localFd: number, remotePath: string) => Promise<number>;

export const openSftpSession: (config: NativeHostConfig) => number;
export const closeSftpSession: (sessionId: number) => void;
export const cancelSftpTransfer: (sessionId: number) => boolean;
export const sftpSessionListDir: (sessionId: number, dirPath: string) => Promise<NativeSftpListResult>;
export const sftpSessionReadFile: (sessionId: number, filePath: string) => Promise<string>;
export const sftpSessionWriteFile: (sessionId: number, filePath: string, content: string) => Promise<void>;
export const sftpSessionMkdir: (sessionId: number, dirPath: string) => Promise<void>;
export const sftpSessionRename: (sessionId: number, oldPath: string, newPath: string) => Promise<void>;
export const sftpSessionChmod: (sessionId: number, filePath: string, octalMode: string) => Promise<void>;
export const sftpSessionDelete: (sessionId: number, targetPath: string) => Promise<void>;
export const sftpSessionDownload: (
  sessionId: number,
  remotePath: string,
  localFd: number,
  onProgress?: (transferred: number, total: number) => void
) => Promise<number>;
export const sftpSessionUpload: (
  sessionId: number,
  localFd: number,
  remotePath: string,
  totalBytes?: number,
  onProgress?: (transferred: number, total: number) => void
) => Promise<number>;

export const generateEd25519Keypair: (comment?: string, passphrase?: string) => NativeKeypairResult;

export interface LocalSysInfoResult {
  ok: boolean;
  sysname: string;
  nodename: string;
  release: string;
  version: string;
  machine: string;
  uid: number;
  fsTotalBytes: number;
  fsFreeBytes: number;
}

export interface LocalNetInterface {
  name: string;
  family: string;
  address: string;
  netmask: string;
  up: boolean;
  running: boolean;
  loopback: boolean;
}

export interface LocalDnsResult {
  ok: boolean;
  host: string;
  canonicalName: string;
  addresses: string[];
  families: string[];
  latencyMs: number;
  error: string;
}

export interface LocalPingResult {
  ok: boolean;
  reachable: boolean;
  usedProtocol: string;
  resolvedIp: string;
  port: number;
  ttl: number;
  latencyMs: number;
  error: string;
}

export interface LocalPortScanEntry {
  port: number;
  status: string;
  latencyMs: number;
  banner: string;
}

export interface LocalPortScanResult {
  ok: boolean;
  host: string;
  resolvedIp: string;
  error: string;
  results: LocalPortScanEntry[];
}

export interface LocalCertInfo {
  ok: boolean;
  error: string;
  subject: string;
  issuer: string;
  serialHex: string;
  notBefore: string;
  notAfter: string;
  daysRemaining: number;
  isExpired: boolean;
  sigAlg: string;
  pubKeyInfo: string;
  sha256Fingerprint: string;
  sanList: string[];
}

export const listKnownHosts: (knownHostsPath: string) => NativeKnownHostEntry[];
export const removeKnownHost: (knownHostsPath: string, host: string, port: number) => boolean;
export const clearKnownHosts: (knownHostsPath: string) => boolean;

export const localSysInfo: (filesDir: string) => LocalSysInfoResult;
export const localNetworkInterfaces: () => LocalNetInterface[];
export const localDnsResolve: (host: string, family?: string) => Promise<LocalDnsResult>;
export const localPingOnce: (host: string, port: number, timeoutMs: number, seq?: number) => Promise<LocalPingResult>;
export const localScanPorts: (host: string, ports: number[], timeoutMs: number) => Promise<LocalPortScanResult>;
export const localInspectX509Cert: (data: Uint8Array | ArrayBuffer, isPem?: boolean) => LocalCertInfo;
