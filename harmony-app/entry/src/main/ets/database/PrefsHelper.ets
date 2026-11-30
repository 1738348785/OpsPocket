import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { ModelProfileItem, ProfileInfo } from '../model/AgentModel';

const PREFS_NAME: string = 'opspocket_prefs';

export class PrefsHelper {
  private static instance: PrefsHelper | null = null;
  private pref: preferences.Preferences | null = null;

  private constructor() {}

  static getInstance(): PrefsHelper {
    if (PrefsHelper.instance === null) {
      PrefsHelper.instance = new PrefsHelper();
    }
    return PrefsHelper.instance;
  }

  async init(context: common.UIAbilityContext): Promise<void> {
    if (this.pref !== null) {
      return;
    }
    this.pref = await preferences.getPreferences(context, PREFS_NAME);
    const seeded: boolean = await this.getBoolean('prefs_seeded', false);
    if (!seeded) {
      const defaults: ModelProfileItem[] = [
        {
          id: 'deepseek-chat',
          name: 'DeepSeek-V3 (推荐)',
          provider: 'DeepSeek',
          baseUrl: 'https://api.deepseek.com/v1',
          apiKey: '',
          modelName: 'deepseek-chat',
          temperature: 0.3
        },
        {
          id: 'qwen-plus',
          name: '通义千问 Qwen-Plus',
          provider: 'Aliyun DashScope',
          baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1',
          apiKey: '',
          modelName: 'qwen-plus',
          temperature: 0.3
        },
        {
          id: 'siliconflow',
          name: '硅基流动 Qwen2.5-72B',
          provider: 'SiliconFlow',
          baseUrl: 'https://api.siliconflow.cn/v1',
          apiKey: '',
          modelName: 'Qwen/Qwen2.5-72B-Instruct',
          temperature: 0.3
        },
        {
          id: 'local-ollama',
          name: '局域网 Ollama',
          provider: 'Ollama',
          baseUrl: 'http://10.0.2.2:11434/v1',
          apiKey: 'ollama',
          modelName: 'qwen2.5:7b',
          temperature: 0.2
        }
      ];
      await this.saveModels(defaults);
      await this.setString('active_model_id', 'deepseek-chat');
      await this.setString('bridge_url', 'ws://10.0.2.2:8765');
      await this.setString('bridge_token', 'opspocket-dev-token');
      await this.setString('run_mode', 'sandbox');
      await this.setNumber('terminal_font_size', 13);
      await this.setBoolean('dark_mode', false);
      await this.setBoolean('simulate_load_error', false);
      await this.setString('profile_name', 'OpsPocket');
      await this.setString('profile_role', 'HarmonyOS / Linux 全栈运维');
      await this.setString('profile_github_user', '1738348785');
      await this.setString('profile_github_url', 'https://github.com/1738348785');
      await this.setString('repo_url', 'https://github.com/1738348785/OpsPocket');
      await this.setBoolean('prefs_seeded', true);
    }
  }

  private async getString(key: string, defVal: string): Promise<string> {
    if (this.pref === null) {
      return defVal;
    }
    const val: preferences.ValueType = await this.pref.get(key, defVal);
    return typeof val === 'string' ? val : defVal;
  }

  private async setString(key: string, val: string): Promise<void> {
    if (this.pref === null) {
      return;
    }
    await this.pref.put(key, val);
    await this.pref.flush();
  }

  private async getNumber(key: string, defVal: number): Promise<number> {
    if (this.pref === null) {
      return defVal;
    }
    const val: preferences.ValueType = await this.pref.get(key, defVal);
    return typeof val === 'number' ? val : defVal;
  }

  private async setNumber(key: string, val: number): Promise<void> {
    if (this.pref === null) {
      return;
    }
    await this.pref.put(key, val);
    await this.pref.flush();
  }

  async getBoolean(key: string, defVal: boolean): Promise<boolean> {
    if (this.pref === null) {
      return defVal;
    }
    const val: preferences.ValueType = await this.pref.get(key, defVal);
    return typeof val === 'boolean' ? val : defVal;
  }

  async setBoolean(key: string, val: boolean): Promise<void> {
    if (this.pref === null) {
      return;
    }
    await this.pref.put(key, val);
    await this.pref.flush();
  }

  async getTerminalFontSize(): Promise<number> {
    return await this.getNumber('terminal_font_size', 13);
  }

  async setTerminalFontSize(size: number): Promise<void> {
    await this.setNumber('terminal_font_size', size);
  }

  async getRunMode(): Promise<string> {
    return await this.getString('run_mode', 'sandbox');
  }

  async setRunMode(mode: string): Promise<void> {
    await this.setString('run_mode', mode);
  }

  async getSimulateLoadError(): Promise<boolean> {
    return await this.getBoolean('simulate_load_error', false);
  }

  async setSimulateLoadError(enabled: boolean): Promise<void> {
    await this.setBoolean('simulate_load_error', enabled);
  }

  async getDarkMode(): Promise<boolean> {
    return await this.getBoolean('dark_mode', false);
  }

  async setDarkMode(isDark: boolean): Promise<void> {
    await this.setBoolean('dark_mode', isDark);
  }

  async getBridgeUrl(): Promise<string> {
    return await this.getString('bridge_url', 'ws://10.0.2.2:8765');
  }

  async setBridgeUrl(url: string): Promise<void> {
    await this.setString('bridge_url', url.trim());
  }

  async getBridgeToken(): Promise<string> {
    return await this.getString('bridge_token', 'opspocket-dev-token');
  }

  async setBridgeToken(token: string): Promise<void> {
    await this.setString('bridge_token', token.trim());
  }

  async getActiveModelId(): Promise<string> {
    return await this.getString('active_model_id', 'deepseek-chat');
  }

  async setActiveModelId(id: string): Promise<void> {
    await this.setString('active_model_id', id);
  }

  async getModels(): Promise<ModelProfileItem[]> {
    const raw: string = await this.getString('models_json', '[]');
    try {
      const parsed: ModelProfileItem[] = JSON.parse(raw) as ModelProfileItem[];
      return Array.isArray(parsed) ? parsed : [];
    } catch (_err) {
      return [];
    }
  }

  async saveModels(models: ModelProfileItem[]): Promise<void> {
    await this.setString('models_json', JSON.stringify(models));
  }

  async getActiveModel(): Promise<ModelProfileItem | null> {
    const models: ModelProfileItem[] = await this.getModels();
    const activeId: string = await this.getActiveModelId();
    for (let i = 0; i < models.length; i++) {
      if (models[i].id === activeId) {
        return models[i];
      }
    }
    return models.length > 0 ? models[0] : null;
  }

  async getProfileInfo(): Promise<ProfileInfo> {
    return {
      name: await this.getString('profile_name', 'OpsPocket'),
      role: await this.getString('profile_role', 'HarmonyOS / Linux 全栈运维'),
      githubUser: await this.getString('profile_github_user', '1738348785'),
      githubUrl: await this.getString('profile_github_url', 'https://github.com/1738348785'),
      repoUrl: await this.getString('repo_url', 'https://github.com/1738348785/OpsPocket')
    };
  }

  async saveProfileInfo(info: ProfileInfo): Promise<void> {
    await this.setString('profile_name', info.name.trim());
    await this.setString('profile_role', info.role.trim());
    await this.setString('profile_github_user', info.githubUser.trim());
    await this.setString('profile_github_url', info.githubUrl.trim());
    await this.setString('repo_url', info.repoUrl.trim());
  }
}
