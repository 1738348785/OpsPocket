import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { ModelProfileItem, ProfileInfo } from '../model/AgentModel';
import { isEncryptedSecret, SecretVault } from './SecretVault';

const PREFS_NAME: string = 'opspocket_prefs';

export class PrefsHelper {
  private static instance: PrefsHelper | null = null;
  private pref: preferences.Preferences | null = null;
  private filesDir: string = '';
  private strictHostKeyCache: boolean = false;

  private constructor() {}

  static getInstance(): PrefsHelper {
    if (PrefsHelper.instance === null) {
      PrefsHelper.instance = new PrefsHelper();
    }
    return PrefsHelper.instance;
  }

  getFilesDir(): string {
    return this.filesDir;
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
    await SecretVault.getInstance().init();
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
      await this.setString('run_mode', 'live');
      await this.setString('ssh_live_mode', 'true');
      await this.setString('ai_live_mode', 'false');
      await this.setNumber('terminal_font_size', 11);
      await this.setBoolean('terminal_font_v2_migrated', true);
      await this.setBoolean('dark_mode', false);
      await this.setBoolean('simulate_load_error', false);
      await this.setString('profile_name', 'OpsPocket');
      await this.setString('profile_role', 'HarmonyOS / Linux 全栈运维');
      await this.setBoolean('ssh_native_default_migrated', true);
      await this.setBoolean('ssh_strict_host_key', false);
      await this.setBoolean('prefs_seeded', true);
    } else {
      const nativeMigrated: boolean = await this.getBoolean('ssh_native_default_migrated', false);
      if (!nativeMigrated) {
        await this.setString('ssh_live_mode', 'true');
        await this.setBoolean('ssh_native_default_migrated', true);
      }
      const fontV2Migrated: boolean = await this.getBoolean('terminal_font_v2_migrated', false);
      if (!fontV2Migrated) {
        const curSize: number = await this.getNumber('terminal_font_size', 13);
        if (curSize === 13) {
          await this.setNumber('terminal_font_size', 11);
        }
        await this.setBoolean('terminal_font_v2_migrated', true);
      }
    }
    this.strictHostKeyCache = await this.getBoolean('ssh_strict_host_key', false);
    await this.migratePlaintextApiKeys();
  }

  private async migratePlaintextApiKeys(): Promise<void> {
    if (!SecretVault.getInstance().isHardwareBacked()) {
      return;
    }
    const raw: string = await this.getString('models_json', '[]');
    try {
      const parsed: ModelProfileItem[] = JSON.parse(raw) as ModelProfileItem[];
      if (!Array.isArray(parsed)) {
        return;
      }
      let needsRewrite: boolean = false;
      for (let i = 0; i < parsed.length; i++) {
        const keyVal: string = typeof parsed[i].apiKey === 'string' ? parsed[i].apiKey : '';
        if (keyVal !== '' && !isEncryptedSecret(keyVal)) {
          needsRewrite = true;
          break;
        }
      }
      if (needsRewrite) {
        const decrypted: ModelProfileItem[] = await this.getModels();
        await this.saveModels(decrypted);
      }
    } catch (_err) {
      // Ignore malformed stored models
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
    return await this.getNumber('terminal_font_size', 11);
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

  getStrictHostKeySync(): boolean {
    return this.strictHostKeyCache;
  }

  async getStrictHostKey(): Promise<boolean> {
    const val: boolean = await this.getBoolean('ssh_strict_host_key', false);
    this.strictHostKeyCache = val;
    return val;
  }

  async setStrictHostKey(enabled: boolean): Promise<void> {
    this.strictHostKeyCache = enabled;
    await this.setBoolean('ssh_strict_host_key', enabled);
  }

  async getLocalTerminalSeeded(): Promise<boolean> {
    return await this.getBoolean('local_terminal_seeded', false);
  }

  async setLocalTerminalSeeded(seeded: boolean): Promise<void> {
    await this.setBoolean('local_terminal_seeded', seeded);
  }

  async getLastTerminalHostId(): Promise<number> {
    return await this.getNumber('last_terminal_host_id', 0);
  }

  async setLastTerminalHostId(hostId: number): Promise<void> {
    if (hostId > 0) {
      await this.setNumber('last_terminal_host_id', hostId);
    }
  }

  async getTerminalHistory(hostKey: string): Promise<string[]> {
    const raw: string = await this.getString(`term_hist_${hostKey}`, '[]');
    try {
      const parsed: string[] = JSON.parse(raw) as string[];
      if (!Array.isArray(parsed)) {
        return [];
      }
      const cleaned: string[] = [];
      for (let i = 0; i < parsed.length; i++) {
        if (typeof parsed[i] === 'string' && parsed[i].trim() !== '') {
          cleaned.push(parsed[i]);
        }
      }
      return cleaned.slice(-40);
    } catch (_err) {
      return [];
    }
  }

  async setTerminalHistory(hostKey: string, items: string[]): Promise<void> {
    const trimmed: string[] = items.slice(-40);
    await this.setString(`term_hist_${hostKey}`, JSON.stringify(trimmed));
  }

  async getDarkMode(): Promise<boolean> {
    return await this.getBoolean('dark_mode', false);
  }

  async setDarkMode(isDark: boolean): Promise<void> {
    await this.setBoolean('dark_mode', isDark);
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
      const vault: SecretVault = SecretVault.getInstance();
      const normalized: ModelProfileItem[] = [];
      for (let i = 0; i < parsed.length; i++) {
        const item: ModelProfileItem = parsed[i];
        const rawKey: string = typeof item.apiKey === 'string' ? item.apiKey : '';
        const plainKey: string = rawKey !== '' ? await vault.decrypt(rawKey) : '';
        normalized.push({
          id: item.id,
          name: item.name,
          baseUrl: item.baseUrl,
          apiKey: plainKey,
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
    const vault: SecretVault = SecretVault.getInstance();
    const toStore: ModelProfileItem[] = [];
    for (let i = 0; i < models.length; i++) {
      const item: ModelProfileItem = models[i];
      const encKey: string = item.apiKey !== '' ? await vault.encrypt(item.apiKey) : '';
      toStore.push({
        id: item.id,
        name: item.name,
        baseUrl: item.baseUrl,
        apiKey: encKey,
        modelName: item.modelName,
        temperature: item.temperature,
        cachedModels: Array.isArray(item.cachedModels) ? item.cachedModels.slice() : []
      });
    }
    await this.setString('models_json', JSON.stringify(toStore));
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
