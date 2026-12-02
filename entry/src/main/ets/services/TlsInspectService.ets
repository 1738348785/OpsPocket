import { BusinessError } from '@kit.BasicServicesKit';
import { socket } from '@kit.NetworkKit';
import sshNative, { LocalCertInfo } from 'libopspocket_ssh.so';

export interface ParsedTlsTarget {
  host: string;
  port: number;
}

export interface TlsInspectResult {
  ok: boolean;
  host: string;
  port: number;
  latencyMs: number;
  protocol: string;
  cipherSuite: string;
  cert: LocalCertInfo | null;
  error: string;
}

export function parseTlsTarget(rawTarget: string, explicitPort: string = ''): ParsedTlsTarget {
  let clean: string = rawTarget.trim();
  if (clean.toLowerCase().startsWith('https://')) {
    clean = clean.substring(8);
  } else if (clean.toLowerCase().startsWith('http://')) {
    clean = clean.substring(7);
  }
  const slashIdx: number = clean.indexOf('/');
  if (slashIdx > 0) {
    clean = clean.substring(0, slashIdx);
  }

  let host: string = clean;
  let port: number = 443;

  if (clean.startsWith('[')) {
    const closeIdx: number = clean.indexOf(']');
    if (closeIdx > 1) {
      host = clean.substring(1, closeIdx);
      const rest: string = clean.substring(closeIdx + 1);
      if (rest.startsWith(':') && /^\d+$/.test(rest.substring(1))) {
        const parsedPort: number = parseInt(rest.substring(1), 10);
        if (parsedPort >= 1 && parsedPort <= 65535) {
          port = parsedPort;
        }
      }
    }
  } else {
    const firstColon: number = clean.indexOf(':');
    const lastColon: number = clean.lastIndexOf(':');
    if (firstColon > 0 && firstColon === lastColon && /^\d+$/.test(clean.substring(lastColon + 1))) {
      host = clean.substring(0, lastColon);
      const parsedPort: number = parseInt(clean.substring(lastColon + 1), 10);
      if (parsedPort >= 1 && parsedPort <= 65535) {
        port = parsedPort;
      }
    }
  }

  const trimmedPort: string = explicitPort.trim();
  if (trimmedPort !== '' && /^\d+$/.test(trimmedPort)) {
    const parsedExplicit: number = parseInt(trimmedPort, 10);
    if (parsedExplicit >= 1 && parsedExplicit <= 65535) {
      port = parsedExplicit;
    }
  }

  return { host: host.trim(), port: port };
}

export async function inspectTlsEndpoint(
  rawTarget: string,
  explicitPort: string = '',
  timeoutMs: number = 6000
): Promise<TlsInspectResult> {
  const parsed: ParsedTlsTarget = parseTlsTarget(rawTarget, explicitPort);
  if (parsed.host === '') {
    return {
      ok: false,
      host: '',
      port: parsed.port,
      latencyMs: 0,
      protocol: '',
      cipherSuite: '',
      cert: null,
      error: '请提供有效的主机名或 IP 地址'
    };
  }

  const isIpv6Literal: boolean = parsed.host.includes(':');
  const addrFamily: number = isIpv6Literal ? 2 : 1;
  const bindAddr: string = isIpv6Literal ? '::' : '0.0.0.0';
  const tls: socket.TLSSocket = socket.constructTLSSocketInstance();
  const startMs: number = Date.now();
  const clampedTimeout: number = timeoutMs >= 1000 && timeoutMs <= 15000 ? timeoutMs : 6000;

  try {
    await tls.bind({ address: bindAddr, port: 0, family: addrFamily });
    await tls.connect({
      address: { address: parsed.host, port: parsed.port, family: addrFamily },
      secureOptions: {},
      skipRemoteValidation: true,
      timeout: clampedTimeout
    });
    const rtt: number = Date.now() - startMs;
    const protocol: string = await tls.getProtocol();
    const ciphers: string[] = await tls.getCipherSuite();
    const remoteCert: socket.X509CertRawData = await tls.getRemoteCertificate();
    const certInfo: LocalCertInfo = sshNative.localInspectX509Cert(
      remoteCert.data,
      remoteCert.encodingFormat === 1
    );
    return {
      ok: true,
      host: parsed.host,
      port: parsed.port,
      latencyMs: rtt,
      protocol: protocol,
      cipherSuite: ciphers.length > 0 ? ciphers.join(', ') : '(negotiated)',
      cert: certInfo,
      error: certInfo.ok ? '' : certInfo.error
    };
  } catch (err) {
    const e: BusinessError = err as BusinessError;
    return {
      ok: false,
      host: parsed.host,
      port: parsed.port,
      latencyMs: Date.now() - startMs,
      protocol: '',
      cipherSuite: '',
      cert: null,
      error: e.message ?? 'TLS 握手失败'
    };
  } finally {
    try {
      await tls.close();
    } catch (_closeErr) {
      // Ignore close errors
    }
  }
}
