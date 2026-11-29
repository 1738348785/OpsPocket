import { relationalStore } from '@kit.ArkData';
import { ChatMessageItem, ChatRole } from '../model/AgentModel';
import { RdbHelper } from './RdbHelper';

export class ChatDao {
  private static readRow(rs: relationalStore.ResultSet): ChatMessageItem {
    const roleStr: string = rs.getString(rs.getColumnIndex('role'));
    const role: ChatRole = roleStr === 'user' ? 'user' : (roleStr === 'tool' ? 'tool' : 'assistant');
    return {
      id: rs.getLong(rs.getColumnIndex('id')),
      sessionId: rs.getString(rs.getColumnIndex('session_id')),
      role: role,
      content: rs.getString(rs.getColumnIndex('content')),
      toolCallsJson: rs.getString(rs.getColumnIndex('tool_calls_json')),
      suggestedCommand: rs.getString(rs.getColumnIndex('suggested_command')),
      createdAt: rs.getLong(rs.getColumnIndex('created_at'))
    };
  }

  static async queryMessages(sessionId: string = 'default', limit: number = 100): Promise<ChatMessageItem[]> {
    const store: relationalStore.RdbStore = RdbHelper.getInstance().getStore();
    const list: ChatMessageItem[] = [];
    const rs: relationalStore.ResultSet = await store.querySql(
      'SELECT * FROM chat_message WHERE session_id = ? ORDER BY created_at ASC, id ASC LIMIT ?',
      [sessionId, limit]
    );
    try {
      while (rs.goToNextRow()) {
        list.push(ChatDao.readRow(rs));
      }
    } finally {
      rs.close();
    }
    return list;
  }

  static async search(keyword: string): Promise<ChatMessageItem[]> {
    const store: relationalStore.RdbStore = RdbHelper.getInstance().getStore();
    const kw: string = `%${keyword.trim()}%`;
    const list: ChatMessageItem[] = [];
    const rs: relationalStore.ResultSet = await store.querySql(
      'SELECT * FROM chat_message WHERE content LIKE ? OR suggested_command LIKE ? ORDER BY created_at DESC LIMIT 30',
      [kw, kw]
    );
    try {
      while (rs.goToNextRow()) {
        list.push(ChatDao.readRow(rs));
      }
    } finally {
      rs.close();
    }
    return list;
  }

  static async insert(msg: ChatMessageItem): Promise<number> {
    const store: relationalStore.RdbStore = RdbHelper.getInstance().getStore();
    const bucket: relationalStore.ValuesBucket = {
      'session_id': msg.sessionId,
      'role': msg.role,
      'content': msg.content,
      'tool_calls_json': msg.toolCallsJson,
      'suggested_command': msg.suggestedCommand,
      'created_at': msg.createdAt > 0 ? msg.createdAt : Date.now()
    };
    return await store.insert('chat_message', bucket);
  }

  static async clearSession(sessionId: string = 'default'): Promise<void> {
    const store: relationalStore.RdbStore = RdbHelper.getInstance().getStore();
    const predicates: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('chat_message');
    predicates.equalTo('session_id', sessionId);
    await store.delete(predicates);
  }

  static async count(): Promise<number> {
    const store: relationalStore.RdbStore = RdbHelper.getInstance().getStore();
    const rs: relationalStore.ResultSet = await store.querySql('SELECT COUNT(*) AS cnt FROM chat_message');
    try {
      return rs.goToFirstRow() ? rs.getLong(rs.getColumnIndex('cnt')) : 0;
    } finally {
      rs.close();
    }
  }
}
