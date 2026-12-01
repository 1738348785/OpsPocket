import { PrefsHelper, SSH_ENGINE_BRIDGE } from '../database/PrefsHelper';
import { HostItem } from '../model/HostModel';
import { ITerminalTransport } from './ITerminalTransport';
import { MockShellTransport } from './MockShellTransport';
import { NativeSshTransport } from './NativeSshTransport';
import { WsSshTransport } from './WsSshTransport';

export class SshTransportFactory {
  static async createTransport(host: HostItem, forceSandbox: boolean = false): Promise<ITerminalTransport> {
    if (forceSandbox || host.mode !== 'ssh') {
      return new MockShellTransport();
    }
    const prefs: PrefsHelper = PrefsHelper.getInstance();
    const sshLive: boolean = await prefs.getSshLiveMode();
    if (!sshLive) {
      return new MockShellTransport();
    }
    const engine: string = await prefs.getSshEngine();
    if (engine === SSH_ENGINE_BRIDGE) {
      return new WsSshTransport();
    }
    return new NativeSshTransport();
  }

  static async createLiveSshTransport(): Promise<ITerminalTransport> {
    const engine: string = await PrefsHelper.getInstance().getSshEngine();
    if (engine === SSH_ENGINE_BRIDGE) {
      return new WsSshTransport();
    }
    return new NativeSshTransport();
  }
}
