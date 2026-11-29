export interface RemoteFileItem {
  name: string;
  path: string;
  isDir: boolean;
  size: number;
  permissions: string;
  modifiedAt: number;
  content: string;
}

export interface SftpReadResult {
  ok: boolean;
  content: string;
  error: string;
}

export interface SftpActionResult {
  ok: boolean;
  error: string;
}
