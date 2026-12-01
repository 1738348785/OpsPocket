import { relationalStore } from '@kit.ArkData';
import { AuthType, HostItem, HostMode } from '../model/HostModel';
import { RdbHelper } from './RdbHelper';

export class HostDao {
  private static readRow(rs: relationalStore.ResultSet): HostItem {
    const modeStr: string = rs.getString(rs.getColumnIndex('mode'));
    const mode: HostMode = modeStr === 'local' ? 'local' : (modeStr === 'sandbox' ? 'sandbox' : 'ssh');
    const authIdx: number = rs.getColumnIndex('auth_type');
    const authStr: string = authIdx >= 0 ? rs.getString(authIdx) : 'password';
    const authType: AuthType = authStr === 'key' ? 'key' : 'password';
    const keyIdx: number = rs.getColumnIndex('private_key');
    const privateKey: string = keyIdx >= 0 ? rs.getString(keyIdx) : '';
    return {
      id: rs.getLong(rs.getColumnIndex('id')),
      name: rs.getString(rs.getColumnIndex('name')),
      mode: mode,
      host: rs.getString(rs.getColumnIndex('host')),
      port: rs.getLong(rs.getColumnIndex('port')),
      username: rs.getString(rs.getColumnIndex('username')),
      authType: authType,
      password: rs.getString(rs.getColumnIndex('password')),
      privateKey: privateKey,
      groupName: rs.getString(rs.getColumnIndex('group_name')),
      remark: rs.getString(rs.getColumnIndex('remark')),
      isPinned: rs.getLong(rs.getColumnIndex('is_pinned')) === 1,
      updatedAt: rs.getLong(rs.getColumnIndex('updated_at'))
    };
  }

  static async queryPage(groupName: string, offset: number, limit: number): Promise<HostItem[]> {
    const store: relationalStore.RdbStore = RdbHelper.getInstance().getStore();
    const list: HostItem[] = [];
    let sql: string = 'SELECT * FROM host_item';
    const args: relationalStore.ValueType[] = [];
    if (groupName !== '全部') {
      sql += ' WHERE group_name = ?';
      args.push(groupName);
    }
    sql += ' ORDER BY is_pinned DESC, updated_at DESC LIMIT ? OFFSET ?';
    args.push(limit);
    args.push(offset);

    const rs: relationalStore.ResultSet = await store.querySql(sql, args);
    try {
      while (rs.goToNextRow()) {
        list.push(HostDao.readRow(rs));
      }
    } finally {
      rs.close();
    }
    return list;
  }

  static async search(keyword: string): Promise<HostItem[]> {
    const store: relationalStore.RdbStore = RdbHelper.getInstance().getStore();
    const kw: string = `%${keyword.trim()}%`;
    const list: HostItem[] = [];
    const rs: relationalStore.ResultSet = await store.querySql(
      'SELECT * FROM host_item WHERE name LIKE ? OR host LIKE ? OR remark LIKE ? OR group_name LIKE ? ORDER BY is_pinned DESC, updated_at DESC',
      [kw, kw, kw, kw]
    );
    try {
      while (rs.goToNextRow()) {
        list.push(HostDao.readRow(rs));
      }
    } finally {
      rs.close();
    }
    return list;
  }

  static async getById(id: number): Promise<HostItem | null> {
    const store: relationalStore.RdbStore = RdbHelper.getInstance().getStore();
    const rs: relationalStore.ResultSet = await store.querySql('SELECT * FROM host_item WHERE id = ?', [id]);
    try {
      if (rs.goToFirstRow()) {
        return HostDao.readRow(rs);
      }
      return null;
    } finally {
      rs.close();
    }
  }

  static async insert(item: HostItem): Promise<number> {
    const store: relationalStore.RdbStore = RdbHelper.getInstance().getStore();
    const bucket: relationalStore.ValuesBucket = {
      'name': item.name,
      'mode': item.mode,
      'host': item.host,
      'port': item.port,
      'username': item.username,
      'auth_type': item.authType,
      'password': item.password,
      'private_key': item.privateKey,
      'group_name': item.groupName,
      'remark': item.remark,
      'is_pinned': item.isPinned ? 1 : 0,
      'updated_at': Date.now()
    };
    return await store.insert('host_item', bucket);
  }

  static async update(item: HostItem): Promise<number> {
    const store: relationalStore.RdbStore = RdbHelper.getInstance().getStore();
    const bucket: relationalStore.ValuesBucket = {
      'name': item.name,
      'mode': item.mode,
      'host': item.host,
      'port': item.port,
      'username': item.username,
      'auth_type': item.authType,
      'password': item.password,
      'private_key': item.privateKey,
      'group_name': item.groupName,
      'remark': item.remark,
      'is_pinned': item.isPinned ? 1 : 0,
      'updated_at': Date.now()
    };
    const predicates: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('host_item');
    predicates.equalTo('id', item.id);
    return await store.update(bucket, predicates);
  }

  static async togglePin(id: number, pinned: boolean): Promise<void> {
    const store: relationalStore.RdbStore = RdbHelper.getInstance().getStore();
    const bucket: relationalStore.ValuesBucket = {
      'is_pinned': pinned ? 1 : 0,
      'updated_at': Date.now()
    };
    const predicates: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('host_item');
    predicates.equalTo('id', id);
    await store.update(bucket, predicates);
  }

  static async deleteById(id: number): Promise<void> {
    const store: relationalStore.RdbStore = RdbHelper.getInstance().getStore();
    const predicates: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('host_item');
    predicates.equalTo('id', id);
    await store.delete(predicates);
  }

  static async count(): Promise<number> {
    const store: relationalStore.RdbStore = RdbHelper.getInstance().getStore();
    const rs: relationalStore.ResultSet = await store.querySql('SELECT COUNT(*) AS cnt FROM host_item');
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
