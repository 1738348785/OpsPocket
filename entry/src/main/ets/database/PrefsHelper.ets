import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { ModelProfileItem, ProfileInfo } from '../model/AgentModel';

const PREFS_NAME: string = 'opspocket_prefs';

export const SSH_ENGINE_NATIVE: string = 'native';
export const SSH_ENGINE_BRIDGE: string = 'bridge';

export class PrefsHelper {
  private static instance: PrefsHelper | null = null;
  private pref: preferences.Preferences | null = null;
  private filesDir: string = '';

  private constructor() {}

  static getInstance(): PrefsHelper {
    if (PrefsHelper.instance === null) {
      PrefsHelper.instance = new PrefsHelper();
    }
    return PrefsHelper.instance;
  }

  getKnownHostsPath(): string {
    if (this.filesDir === '') {
      return '';
    }
    return `${this.filesDir}/opspocket_known_hosts`;
  }

  async init(context: common.UIAbilityContext): Promise<void> {
    this.filesDir = context.filesDir;
    if (this.pref !== null) {
      return;
    }
    this.pref = await preferences.getPreferences(context, PREFS_NAME);
    const seeded: boolean = await this.getBoolean('prefs_seeded', false);
    if (!seeded) {
      const defaults: ModelProfileItem[] = [
        {
          id: 'deepseek',
          name: 'DeepSeek',
          baseUrl: 'https://api.deepseek.com/v1',
          apiKey: '',
          modelName: '',
          temperature: 0.3,
          cachedModels: []
        }
      ];
      await this.saveModels(defaults);
      await this.setString('active_model_id', 'deepseek');
      await this.setString('bridge_url', 'ws://10.0.2.2:8765');
      await this.setString('bridge_token', '');
      await this.setString('run_mode', 'live');
      await this.setString('ssh_live_mode', 'true');
      await this.setString('ssh_engine', SSH_ENGINE_NATIVE);
      await this.setString('ai_live_mode', 'false');
      await this.setNumber('terminal_font_size', 13);
      await this.setBoolean('dark_mode', false);
      await this.setBoolean('simulate_load_error', false);
      await this.setString('profile_name', 'OpsPocket');
      await this.setString('profile_role', 'HarmonyOS / Linux 全栈运维');
      await this.setBoolean('ssh_native_default_migrated', true);
      await this.setBoolean('prefs_seeded', true);
    } else {
      const nativeMigrated: boolean = await this.getBoolean('ssh_native_default_migrated', false);
      if (!nativeMigrated) {
        await this.setString('ssh_engine', SSH_ENGINE_NATIVE);
        await this.setString('ssh_live_mode', 'true');
        await this.setBoolean('ssh_native_default_migrated', true);
      }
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

  async getSshLiveMode(): Promise<boolean> {
    const val: string = await this.getString('ssh_live_mode', '');
    if (val === 'true') {
      return true;
    }
    if (val === 'false') {
      return false;
    }
    return (await this.getRunMode()) === 'live';
  }

  async setSshLiveMode(enabled: boolean): Promise<void> {
    await this.setString('ssh_live_mode', enabled ? 'true' : 'false');
    await this.setRunMode(enabled ? 'live' : 'sandbox');
  }

  async getSshEngine(): Promise<string> {
    const val: string = await this.getString('ssh_engine', SSH_ENGINE_NATIVE);
    return val === SSH_ENGINE_BRIDGE ? SSH_ENGINE_BRIDGE : SSH_ENGINE_NATIVE;
  }

  async setSshEngine(engine: string): Promise<void> {
    await this.setString('ssh_engine', engine === SSH_ENGINE_BRIDGE ? SSH_ENGINE_BRIDGE : SSH_ENGINE_NATIVE);
  }

  async getAiLiveMode(): Promise<boolean> {
    const val: string = await this.getString('ai_live_mode', 'false');
    return val === 'true';
  }

  async setAiLiveMode(enabled: boolean): Promise<void> {
    await this.setString('ai_live_mode', enabled ? 'true' : 'false');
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
    return await this.getString('bridge_token', '');
  }

  async setBridgeToken(token: string): Promise<void> {
    await this.setString('bridge_token', token.trim());
  }

  async getActiveModelId(): Promise<string> {
    return await this.getString('active_model_id', 'deepseek');
  }

  async setActiveModelId(id: string): Promise<void> {
    await this.setString('active_model_id', id);
  }

  async getModels(): Promise<ModelProfileItem[]> {
    const raw: string = await this.getString('models_json', '[]');
    try {
      const parsed: ModelProfileItem[] = JSON.parse(raw) as ModelProfileItem[];
      if (!Array.isArray(parsed)) {
        return [];
      }
      const normalized: ModelProfileItem[] = [];
      for (let i = 0; i < parsed.length; i++) {
        const item: ModelProfileItem = parsed[i];
        normalized.push({
          id: item.id,
          name: item.name,
          baseUrl: item.baseUrl,
          apiKey: item.apiKey,
          modelName: item.modelName,
          temperature: item.temperature,
          cachedModels: Array.isArray(item.cachedModels) ? item.cachedModels : []
        });
      }
      return normalized;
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
      role: await this.getString('profile_role', 'HarmonyOS / Linux 全栈运维')
    };
  }

  async saveProfileInfo(info: ProfileInfo): Promise<void> {
    await this.setString('profile_name', info.name.trim());
    await this.setString('profile_role', info.role.trim());
  }
}
