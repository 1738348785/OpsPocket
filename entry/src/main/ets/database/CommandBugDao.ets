import { relationalStore } from '@kit.ArkData';
import { BugStatus, CommandBugItem, EntryKind } from '../model/CommandBugModel';
import { RdbHelper } from './RdbHelper';

export class CommandBugDao {
  private static readRow(rs: relationalStore.ResultSet): CommandBugItem {
    const kindStr: string = rs.getString(rs.getColumnIndex('kind'));
    const statusStr: string = rs.getString(rs.getColumnIndex('status'));
    const kind: EntryKind = kindStr === 'bug' ? 'bug' : 'macro';
    const status: BugStatus = statusStr === 'open' ? 'open' : 'resolved';
    return {
      id: rs.getLong(rs.getColumnIndex('id')),
      kind: kind,
      title: rs.getString(rs.getColumnIndex('title')),
      category: rs.getString(rs.getColumnIndex('category')),
      commandText: rs.getString(rs.getColumnIndex('command_text')),
      note: rs.getString(rs.getColumnIndex('note')),
      status: status,
      isFavorite: rs.getLong(rs.getColumnIndex('is_favorite')) === 1,
      updatedAt: rs.getLong(rs.getColumnIndex('updated_at'))
    };
  }

  static async queryPage(
    kind: EntryKind,
    category: string,
    offset: number,
    limit: number
  ): Promise<CommandBugItem[]> {
    const store: relationalStore.RdbStore = RdbHelper.getInstance().getStore();
    const list: CommandBugItem[] = [];
    let sql: string = 'SELECT * FROM snippet_bug_item WHERE kind = ?';
    const args: relationalStore.ValueType[] = [kind];
    if (category !== '全部') {
      sql += ' AND category = ?';
      args.push(category);
    }
    sql += ' ORDER BY is_favorite DESC, updated_at DESC LIMIT ? OFFSET ?';
    args.push(limit);
    args.push(offset);

    const rs: relationalStore.ResultSet = await store.querySql(sql, args);
    try {
      while (rs.goToNextRow()) {
        list.push(CommandBugDao.readRow(rs));
      }
    } finally {
      rs.close();
    }
    return list;
  }

  static async search(keyword: string, kindFilter: string): Promise<CommandBugItem[]> {
    const store: relationalStore.RdbStore = RdbHelper.getInstance().getStore();
    const kw: string = `%${keyword.trim()}%`;
    const list: CommandBugItem[] = [];
    let sql: string =
      'SELECT * FROM snippet_bug_item WHERE (title LIKE ? OR command_text LIKE ? OR note LIKE ? OR category LIKE ?)';
    const args: relationalStore.ValueType[] = [kw, kw, kw, kw];
    if (kindFilter === 'macro' || kindFilter === 'bug') {
      sql += ' AND kind = ?';
      args.push(kindFilter);
    }
    sql += ' ORDER BY is_favorite DESC, updated_at DESC';

    const rs: relationalStore.ResultSet = await store.querySql(sql, args);
    try {
      while (rs.goToNextRow()) {
        list.push(CommandBugDao.readRow(rs));
      }
    } finally {
      rs.close();
    }
    return list;
  }

  static async getById(id: number): Promise<CommandBugItem | null> {
    const store: relationalStore.RdbStore = RdbHelper.getInstance().getStore();
    const rs: relationalStore.ResultSet = await store.querySql('SELECT * FROM snippet_bug_item WHERE id = ?', [id]);
    try {
      return rs.goToFirstRow() ? CommandBugDao.readRow(rs) : null;
    } finally {
      rs.close();
    }
  }

  static async insert(item: CommandBugItem): Promise<number> {
    const store: relationalStore.RdbStore = RdbHelper.getInstance().getStore();
    const bucket: relationalStore.ValuesBucket = {
      'kind': item.kind,
      'title': item.title,
      'category': item.category,
      'command_text': item.commandText,
      'note': item.note,
      'status': item.status,
      'is_favorite': item.isFavorite ? 1 : 0,
      'updated_at': Date.now()
    };
    return await store.insert('snippet_bug_item', bucket);
  }

  static async update(item: CommandBugItem): Promise<number> {
    const store: relationalStore.RdbStore = RdbHelper.getInstance().getStore();
    const bucket: relationalStore.ValuesBucket = {
      'kind': item.kind,
      'title': item.title,
      'category': item.category,
      'command_text': item.commandText,
      'note': item.note,
      'status': item.status,
      'is_favorite': item.isFavorite ? 1 : 0,
      'updated_at': Date.now()
    };
    const predicates: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('snippet_bug_item');
    predicates.equalTo('id', item.id);
    return await store.update(bucket, predicates);
  }

  static async toggleStatus(id: number, status: BugStatus): Promise<void> {
    const store: relationalStore.RdbStore = RdbHelper.getInstance().getStore();
    const bucket: relationalStore.ValuesBucket = {
      'status': status,
      'updated_at': Date.now()
    };
    const predicates: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('snippet_bug_item');
    predicates.equalTo('id', id);
    await store.update(bucket, predicates);
  }

  static async toggleFavorite(id: number, fav: boolean): Promise<void> {
    const store: relationalStore.RdbStore = RdbHelper.getInstance().getStore();
    const bucket: relationalStore.ValuesBucket = {
      'is_favorite': fav ? 1 : 0,
      'updated_at': Date.now()
    };
    const predicates: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('snippet_bug_item');
    predicates.equalTo('id', id);
    await store.update(bucket, predicates);
  }

  static async deleteById(id: number): Promise<void> {
    const store: relationalStore.RdbStore = RdbHelper.getInstance().getStore();
    const predicates: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('snippet_bug_item');
    predicates.equalTo('id', id);
    await store.delete(predicates);
  }

  static async countByKind(kind?: EntryKind): Promise<number> {
    const store: relationalStore.RdbStore = RdbHelper.getInstance().getStore();
    let sql: string = 'SELECT COUNT(*) AS cnt FROM snippet_bug_item';
    const args: relationalStore.ValueType[] = [];
    if (kind !== undefined) {
      sql += ' WHERE kind = ?';
      args.push(kind);
    }
    const rs: relationalStore.ResultSet = await store.querySql(sql, args);
    try {
      if (!rs.goToFirstRow()) {
        return 0;
      }
      const idx: number = rs.getColumnIndex('cnt');
      return rs.getLong(idx >= 0 ? idx : 0);
    } finally {
      rs.close();
    }
  }
}
