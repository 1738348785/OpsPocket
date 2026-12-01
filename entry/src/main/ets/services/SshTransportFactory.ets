import { PrefsHelper } from '../database/PrefsHelper';
import { HostItem } from '../model/HostModel';
import { ITerminalTransport } from './ITerminalTransport';
import { LocalShellTransport } from './LocalShellTransport';
import { MockShellTransport } from './MockShellTransport';
import { NativeSshTransport } from './NativeSshTransport';

export class SshTransportFactory {
  static async createTransport(host: HostItem, forceSandbox: boolean = false): Promise<ITerminalTransport> {
    if (host.mode === 'local') {
      return new LocalShellTransport();
    }
    if (forceSandbox || host.mode !== 'ssh') {
      return new MockShellTransport();
    }
    const sshLive: boolean = await PrefsHelper.getInstance().getSshLiveMode();
    if (!sshLive) {
      return new MockShellTransport();
    }
    return new NativeSshTransport();
  }

  static async createLiveSshTransport(): Promise<ITerminalTransport> {
    return new NativeSshTransport();
  }
}
