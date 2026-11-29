export type HostMode = 'sandbox' | 'ssh';

export interface HostItem {
  id: number;
  name: string;
  mode: HostMode;
  host: string;
  port: number;
  username: string;
  password: string;
  groupName: string;
  remark: string;
  isPinned: boolean;
  updatedAt: number;
}

export function createDefaultHost(): HostItem {
  return {
    id: 0,
    name: '',
    mode: 'ssh',
    host: '',
    port: 22,
    username: 'root',
    password: '',
    groupName: '云服务器',
    remark: '',
    isPinned: false,
    updatedAt: Date.now()
  };
}

export function cloneHostItem(src: HostItem): HostItem {
  return {
    id: src.id,
    name: src.name,
    mode: src.mode,
    host: src.host,
    port: src.port,
    username: src.username,
    password: src.password,
    groupName: src.groupName,
    remark: src.remark,
    isPinned: src.isPinned,
    updatedAt: src.updatedAt
  };
}
