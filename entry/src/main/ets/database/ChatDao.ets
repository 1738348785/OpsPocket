import { relationalStore } from '@kit.ArkData';
import { ChatMessageItem, ChatRole, ChatSessionSummary } from '../model/AgentModel';
import { RdbHelper } from './RdbHelper';

export class ChatDao {
  private static readRow(rs: relationalStore.ResultSet): ChatMessageItem {
    const roleStr: string = rs.getString(rs.getColumnIndex('role'));
    const role: ChatRole = roleStr === 'user' ? 'user' : (roleStr === 'tool' ? 'tool' : 'assistant');
    const reasonIdx: number = rs.getColumnIndex('reasoning_text');
    const reasoningText: string = reasonIdx >= 0 ? rs.getString(reasonIdx) : '';
    return {
      id: rs.getLong(rs.getColumnIndex('id')),
      sessionId: rs.getString(rs.getColumnIndex('session_id')),
      role: role,
      content: rs.getString(rs.getColumnIndex('content')),
      reasoningText: reasoningText,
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

  static async getRecentMessages(sessionId: string, limit: number): Promise<ChatMessageItem[]> {
    const all: ChatMessageItem[] = await ChatDao.queryMessages(sessionId, 200);
    if (all.length <= limit) {
      return all;
    }
    return all.slice(all.length - limit);
  }

  static async queryRecentAll(limit: number = 10): Promise<ChatMessageItem[]> {
    const store: relationalStore.RdbStore = RdbHelper.getInstance().getStore();
    const list: ChatMessageItem[] = [];
    const rs: relationalStore.ResultSet = await store.querySql(
      'SELECT * FROM chat_message ORDER BY created_at DESC, id DESC LIMIT ?',
      [limit]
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

  static async listSessions(): Promise<ChatSessionSummary[]> {
    const store: relationalStore.RdbStore = RdbHelper.getInstance().getStore();
    const rs: relationalStore.ResultSet = await store.querySql(
      'SELECT session_id, COUNT(*) AS cnt, MAX(created_at) AS last_ts FROM chat_message GROUP BY session_id ORDER BY last_ts DESC'
    );
    const summaries: ChatSessionSummary[] = [];
    try {
      while (rs.goToNextRow()) {
        const sid: string = rs.getString(rs.getColumnIndex('session_id'));
        const cnt: number = rs.getLong(rs.getColumnIndex('cnt'));
        const lastTs: number = rs.getLong(rs.getColumnIndex('last_ts'));
        summaries.push({
          sessionId: sid,
          title: sid === 'default' ? '默认运维会话' : sid,
          messageCount: cnt,
          lastTime: lastTs
        });
      }
    } finally {
      rs.close();
    }
    if (summaries.length === 0) {
      summaries.push({
        sessionId: '会话-1',
        title: '会话-1',
        messageCount: 0,
        lastTime: Date.now()
      });
    }
    return summaries;
  }

  static async renameSession(oldSessionId: string, newTitle: string): Promise<boolean> {
    const cleanNew: string = newTitle.trim();
    if (cleanNew === '' || cleanNew === 'default' || cleanNew === '默认运维会话') {
      return false;
    }
    if (cleanNew === oldSessionId) {
      return true;
    }
    const store: relationalStore.RdbStore = RdbHelper.getInstance().getStore();
    const checkRs: relationalStore.ResultSet = await store.querySql(
      'SELECT COUNT(*) AS cnt FROM chat_message WHERE session_id = ?',
      [cleanNew]
    );
    try {
      if (checkRs.goToFirstRow()) {
        const cnt: number = checkRs.getLong(0);
        if (cnt > 0) {
          return false;
        }
      }
    } finally {
      checkRs.close();
    }
    await store.executeSql(
      'UPDATE chat_message SET session_id = ? WHERE session_id = ?',
      [cleanNew, oldSessionId]
    );
    return true;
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
      'reasoning_text': msg.reasoningText ?? '',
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
