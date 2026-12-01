export type HostMode = 'local' | 'sandbox' | 'ssh';
export type AuthType = 'password' | 'key';

export interface HostItem {
  id: number;
  name: string;
  mode: HostMode;
  host: string;
  port: number;
  username: string;
  authType: AuthType;
  password: string;
  privateKey: string;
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
    authType: 'password',
    password: '',
    privateKey: '',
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
    authType: src.authType,
    password: src.password,
    privateKey: src.privateKey,
    groupName: src.groupName,
    remark: src.remark,
    isPinned: src.isPinned,
    updatedAt: src.updatedAt
  };
}
