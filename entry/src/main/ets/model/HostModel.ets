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

function commandPickerHostRank(item: HostItem, lastHostId: number): number {
  if (lastHostId > 0 && item.id === lastHostId && item.mode !== 'local') {
    return 0;
  }
  if (item.mode === 'ssh') {
    return 1;
  }
  if (item.mode === 'sandbox') {
    return 2;
  }
  return 3;
}

export function sortHostsForCommandPicker(hosts: HostItem[], lastHostId: number = 0): HostItem[] {
  const indexed: HostItem[] = [];
  for (let i = 0; i < hosts.length; i++) {
    indexed.push(hosts[i]);
  }
  indexed.sort((a: HostItem, b: HostItem) => {
    const ra: number = commandPickerHostRank(a, lastHostId);
    const rb: number = commandPickerHostRank(b, lastHostId);
    if (ra !== rb) {
      return ra - rb;
    }
    if (a.isPinned !== b.isPinned) {
      return a.isPinned ? -1 : 1;
    }
    return b.updatedAt - a.updatedAt;
  });
  return indexed;
}
