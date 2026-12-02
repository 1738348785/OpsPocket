import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { huks } from '@kit.UniversalKeystoreKit';
import { base64ToBytes, bytesToBase64, stringToUtf8Bytes, utf8BytesToString } from '../common/CalcUtils';

const VAULT_KEY_ALIAS: string = 'opspocket_api_key_aes256_v1';
const VAULT_AAD: string = 'OpsPocketSecretVaultV1';
const ENC_PREFIX: string = 'enc:v1:';
const GCM_NONCE_BYTES: number = 12;
const GCM_TAG_BYTES: number = 16;

export function isEncryptedSecret(val: string): boolean {
  return val.startsWith(ENC_PREFIX);
}

export class SecretVault {
  private static instance: SecretVault | null = null;
  private huksReady: boolean = false;
  private initAttempted: boolean = false;

  private constructor() {}

  static getInstance(): SecretVault {
    if (SecretVault.instance === null) {
      SecretVault.instance = new SecretVault();
    }
    return SecretVault.instance;
  }

  isHardwareBacked(): boolean {
    return this.huksReady;
  }

  async init(): Promise<void> {
    if (this.huksReady) {
      return;
    }
    this.initAttempted = true;
    try {
      const emptyOpts: huks.HuksOptions = { properties: [] };
      let exists: boolean = false;
      try {
        exists = await huks.isKeyItemExist(VAULT_KEY_ALIAS, emptyOpts);
      } catch (_existErr) {
        exists = false;
      }
      if (!exists) {
        const genOpts: huks.HuksOptions = {
          properties: [
            { tag: huks.HuksTag.HUKS_TAG_ALGORITHM, value: huks.HuksKeyAlg.HUKS_ALG_AES },
            { tag: huks.HuksTag.HUKS_TAG_KEY_SIZE, value: huks.HuksKeySize.HUKS_AES_KEY_SIZE_256 },
            {
              tag: huks.HuksTag.HUKS_TAG_PURPOSE,
              value: huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_ENCRYPT | huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_DECRYPT
            },
            { tag: huks.HuksTag.HUKS_TAG_BLOCK_MODE, value: huks.HuksCipherMode.HUKS_MODE_GCM },
            { tag: huks.HuksTag.HUKS_TAG_PADDING, value: huks.HuksKeyPadding.HUKS_PADDING_NONE }
          ]
        };
        await huks.generateKeyItem(VAULT_KEY_ALIAS, genOpts);
      }
      this.huksReady = true;
    } catch (_err) {
      this.huksReady = false;
    }
  }

  private async generateNonce(): Promise<Uint8Array> {
    const rand: cryptoFramework.Random = cryptoFramework.createRandom();
    const blob: cryptoFramework.DataBlob = await rand.generateRandom(GCM_NONCE_BYTES);
    return blob.data;
  }

  async encrypt(plainText: string): Promise<string> {
    if (plainText === '' || isEncryptedSecret(plainText)) {
      return plainText;
    }
    if (!this.huksReady && !this.initAttempted) {
      await this.init();
    }
    if (!this.huksReady) {
      return plainText;
    }
    let handle: number = -1;
    try {
      const nonce: Uint8Array = await this.generateNonce();
      const plainBytes: Uint8Array = stringToUtf8Bytes(plainText);
      const aadBytes: Uint8Array = stringToUtf8Bytes(VAULT_AAD);
      const props: huks.HuksParam[] = [
        { tag: huks.HuksTag.HUKS_TAG_ALGORITHM, value: huks.HuksKeyAlg.HUKS_ALG_AES },
        { tag: huks.HuksTag.HUKS_TAG_KEY_SIZE, value: huks.HuksKeySize.HUKS_AES_KEY_SIZE_256 },
        { tag: huks.HuksTag.HUKS_TAG_PURPOSE, value: huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_ENCRYPT },
        { tag: huks.HuksTag.HUKS_TAG_BLOCK_MODE, value: huks.HuksCipherMode.HUKS_MODE_GCM },
        { tag: huks.HuksTag.HUKS_TAG_PADDING, value: huks.HuksKeyPadding.HUKS_PADDING_NONE },
        { tag: huks.HuksTag.HUKS_TAG_NONCE, value: nonce },
        { tag: huks.HuksTag.HUKS_TAG_ASSOCIATED_DATA, value: aadBytes }
      ];
      const initOpts: huks.HuksOptions = { properties: props };
      const initRes: huks.HuksSessionHandle = await huks.initSession(VAULT_KEY_ALIAS, initOpts);
      handle = initRes.handle;

      const finishOpts: huks.HuksOptions = {
        properties: props,
        inData: plainBytes
      };
      const finishRes: huks.HuksReturnResult = await huks.finishSession(handle, finishOpts);
      handle = -1;
      if (finishRes.outData === undefined || finishRes.outData.length < GCM_TAG_BYTES) {
        return plainText;
      }
      return `${ENC_PREFIX}${bytesToBase64(nonce)}:${bytesToBase64(finishRes.outData)}`;
    } catch (_err) {
      if (handle >= 0) {
        try {
          await huks.abortSession(handle, { properties: [] });
        } catch (_abortErr) {
          // Ignore abort failure
        }
      }
      return plainText;
    }
  }

  async decrypt(storedText: string): Promise<string> {
    if (storedText === '' || !isEncryptedSecret(storedText)) {
      return storedText;
    }
    if (!this.huksReady && !this.initAttempted) {
      await this.init();
    }
    if (!this.huksReady) {
      return '';
    }
    const payload: string = storedText.substring(ENC_PREFIX.length);
    const sepIdx: number = payload.indexOf(':');
    if (sepIdx <= 0 || sepIdx >= payload.length - 1) {
      return '';
    }
    const nonceBytes: Uint8Array | null = base64ToBytes(payload.substring(0, sepIdx));
    const cipherWithTag: Uint8Array | null = base64ToBytes(payload.substring(sepIdx + 1));
    if (
      nonceBytes === null ||
      cipherWithTag === null ||
      nonceBytes.length !== GCM_NONCE_BYTES ||
      cipherWithTag.length < GCM_TAG_BYTES
    ) {
      return '';
    }

    const ctOnly: Uint8Array = cipherWithTag.slice(0, cipherWithTag.length - GCM_TAG_BYTES);
    const aeTag: Uint8Array = cipherWithTag.slice(cipherWithTag.length - GCM_TAG_BYTES);
    let handle: number = -1;
    try {
      const aadBytes: Uint8Array = stringToUtf8Bytes(VAULT_AAD);
      const props: huks.HuksParam[] = [
        { tag: huks.HuksTag.HUKS_TAG_ALGORITHM, value: huks.HuksKeyAlg.HUKS_ALG_AES },
        { tag: huks.HuksTag.HUKS_TAG_KEY_SIZE, value: huks.HuksKeySize.HUKS_AES_KEY_SIZE_256 },
        { tag: huks.HuksTag.HUKS_TAG_PURPOSE, value: huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_DECRYPT },
        { tag: huks.HuksTag.HUKS_TAG_BLOCK_MODE, value: huks.HuksCipherMode.HUKS_MODE_GCM },
        { tag: huks.HuksTag.HUKS_TAG_PADDING, value: huks.HuksKeyPadding.HUKS_PADDING_NONE },
        { tag: huks.HuksTag.HUKS_TAG_NONCE, value: nonceBytes },
        { tag: huks.HuksTag.HUKS_TAG_ASSOCIATED_DATA, value: aadBytes },
        { tag: huks.HuksTag.HUKS_TAG_AE_TAG, value: aeTag }
      ];
      const initOpts: huks.HuksOptions = { properties: props };
      const initRes: huks.HuksSessionHandle = await huks.initSession(VAULT_KEY_ALIAS, initOpts);
      handle = initRes.handle;

      const finishOpts: huks.HuksOptions = {
        properties: props,
        inData: ctOnly
      };
      const finishRes: huks.HuksReturnResult = await huks.finishSession(handle, finishOpts);
      handle = -1;
      if (finishRes.outData === undefined) {
        return '';
      }
      const nums: number[] = [];
      for (let i = 0; i < finishRes.outData.length; i++) {
        nums.push(finishRes.outData[i]);
      }
      return utf8BytesToString(nums);
    } catch (_err) {
      if (handle >= 0) {
        try {
          await huks.abortSession(handle, { properties: [] });
        } catch (_abortErr) {
          // Ignore abort failure
        }
      }
      return '';
    }
  }
}
