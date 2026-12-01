import { HostItem } from '../model/HostModel';
import { RemoteFileItem, SftpActionResult, SftpReadResult } from '../model/SftpModel';

export interface TransportCallbacks {
  onOutput: (text: string) => void;
  onStatusChange: (connected: boolean, label: string) => void;
  onError: (message: string) => void;
}

export interface ITerminalTransport {
  connect(host: HostItem, callbacks: TransportCallbacks): Promise<void>;
  disconnect(): Promise<void>;
  sendCommand(cmd: string): Promise<void>;
  sendRaw(data: string): Promise<void>;
  resize(cols: number, rows: number): Promise<void>;
  autocomplete(prefix: string): Promise<string>;
  shouldEchoCommand(): boolean;
  isConnected(): boolean;
  getCwd(): string;
  listDir(host: HostItem, path: string): Promise<RemoteFileItem[]>;
  readFile(host: HostItem, path: string): Promise<SftpReadResult>;
  writeFile(host: HostItem, path: string, content: string): Promise<SftpActionResult>;
  makeDir(host: HostItem, path: string): Promise<SftpActionResult>;
  renamePath(host: HostItem, oldPath: string, newPath: string): Promise<SftpActionResult>;
  chmodPath(host: HostItem, path: string, octalMode: string): Promise<SftpActionResult>;
  deletePath(host: HostItem, path: string): Promise<SftpActionResult>;
}
