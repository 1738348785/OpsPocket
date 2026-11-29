export type EntryKind = 'macro' | 'bug';
export type BugStatus = 'open' | 'resolved';

export interface CommandBugItem {
  id: number;
  kind: EntryKind;
  title: string;
  category: string;
  commandText: string;
  note: string;
  status: BugStatus;
  isFavorite: boolean;
  updatedAt: number;
}

export function createDefaultCommandBug(kind: EntryKind): CommandBugItem {
  return {
    id: 0,
    kind: kind,
    title: '',
    category: 'Linux',
    commandText: '',
    note: '',
    status: kind === 'bug' ? 'open' : 'resolved',
    isFavorite: false,
    updatedAt: Date.now()
  };
}

export function cloneCommandBugItem(src: CommandBugItem): CommandBugItem {
  return {
    id: src.id,
    kind: src.kind,
    title: src.title,
    category: src.category,
    commandText: src.commandText,
    note: src.note,
    status: src.status,
    isFavorite: src.isFavorite,
    updatedAt: src.updatedAt
  };
}
