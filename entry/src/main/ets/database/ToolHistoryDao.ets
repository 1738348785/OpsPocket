import { relationalStore } from '@kit.ArkData';
import { ToolHistoryItem, ToolType } from '../model/ToolHistoryModel';
import { RdbHelper } from './RdbHelper';

export class ToolHistoryDao {
  private static parseToolType(val: string): ToolType {
    if (val === 'probe' || val === 'chmod' || val === 'cron' || val === 'cidr' || val === 'hash' || val === 'base') {
      return val;
    }
    return 'probe';
  }

  private static readRow(rs: relationalStore.ResultSet): ToolHistoryItem {
    return {
      id: rs.getLong(rs.getColumnIndex('id')),
      toolType: ToolHistoryDao.parseToolType(rs.getString(rs.getColumnIndex('tool_type'))),
      inputSummary: rs.getString(rs.getColumnIndex('input_summary')),
      outputSummary: rs.getString(rs.getColumnIndex('output_summary')),
      createdAt: rs.getLong(rs.getColumnIndex('created_at'))
    };
  }

  static async queryRecent(limit: number = 30): Promise<ToolHistoryItem[]> {
    const store: relationalStore.RdbStore = RdbHelper.getInstance().getStore();
    const list: ToolHistoryItem[] = [];
    const rs: relationalStore.ResultSet = await store.querySql(
      'SELECT * FROM tool_history ORDER BY created_at DESC, id DESC LIMIT ?',
      [limit]
    );
    try {
      while (rs.goToNextRow()) {
        list.push(ToolHistoryDao.readRow(rs));
      }
    } finally {
      rs.close();
    }
    return list;
  }

  static async insert(item: ToolHistoryItem): Promise<number> {
    const store: relationalStore.RdbStore = RdbHelper.getInstance().getStore();
    const bucket: relationalStore.ValuesBucket = {
      'tool_type': item.toolType,
      'input_summary': item.inputSummary,
      'output_summary': item.outputSummary,
      'created_at': item.createdAt > 0 ? item.createdAt : Date.now()
    };
    return await store.insert('tool_history', bucket);
  }

  static async deleteById(id: number): Promise<void> {
    const store: relationalStore.RdbStore = RdbHelper.getInstance().getStore();
    const predicates: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('tool_history');
    predicates.equalTo('id', id);
    await store.delete(predicates);
  }

  static async clearAll(): Promise<void> {
    const store: relationalStore.RdbStore = RdbHelper.getInstance().getStore();
    await store.executeSql('DELETE FROM tool_history');
  }

  static async count(): Promise<number> {
    const store: relationalStore.RdbStore = RdbHelper.getInstance().getStore();
    const rs: relationalStore.ResultSet = await store.querySql('SELECT COUNT(*) AS cnt FROM tool_history');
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
