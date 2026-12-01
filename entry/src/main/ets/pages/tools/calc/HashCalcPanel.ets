import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { AppColors } from '../../../common/Constants';
import { fromBase64, parseLocalDateTimeMs, stringToUtf8Bytes, toBase64 } from '../../../common/CalcUtils';
import { ThemePalette, getCardShadow, getPalette } from '../../../common/ThemeManager';
import { copyToClipboard, formatErrorMessage, formatTimestamp, showToast } from '../../../common/Utils';
import { ToolHistoryDao } from '../../../database/ToolHistoryDao';

@Component
export struct HashCalcPanel {
  @StorageProp('darkMode') isDark: boolean = false;
  @State rawText: string = 'opspocket';
  @State encodedOutput: string = '';
  @State tsInput: string = `${Math.floor(Date.now() / 1000)}`;
  @State tsOutput: string = formatTimestamp(Date.now());
  @State dateInput: string = formatTimestamp(Date.now());
  @State dateToTsOutput: string = `${Math.floor(Date.now() / 1000)}`;

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  private generateUuidV4(): string {
    const bytes: Uint8Array = new Uint8Array(16);
    try {
      const rand: cryptoFramework.Random = cryptoFramework.createRandom();
      const blob: cryptoFramework.DataBlob = rand.generateRandomSync(16);
      for (let i = 0; i < 16 && i < blob.data.length; i++) {
        bytes[i] = blob.data[i];
      }
    } catch (_err) {
      for (let i = 0; i < 16; i++) {
        bytes[i] = Math.floor(Math.random() * 256);
      }
    }
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    let out: string = '';
    for (let i = 0; i < 16; i++) {
      if (i === 4 || i === 6 || i === 8 || i === 10) {
        out += '-';
      }
      out += bytes[i].toString(16).padStart(2, '0');
    }
    return out;
  }

  private async computeDigest(algName: string, text: string): Promise<void> {
    try {
      const md: cryptoFramework.Md = cryptoFramework.createMd(algName);
      const dataBlob: cryptoFramework.DataBlob = { data: stringToUtf8Bytes(text) };
      await md.update(dataBlob);
      const digest: cryptoFramework.DataBlob = await md.digest();
      let hex: string = '';
      for (let i = 0; i < digest.data.length; i++) {
        const h: string = digest.data[i].toString(16);
        hex += h.length === 1 ? `0${h}` : h;
      }
      this.encodedOutput = hex;
      await ToolHistoryDao.insert({
        id: 0,
        toolType: 'hash',
        inputSummary: `${algName}("${text}")`,
        outputSummary: hex,
        createdAt: Date.now()
      });
      showToast(`已计算 ${algName} 并记录历史`);
    } catch (err) {
      showToast(`哈希计算异常: ${formatErrorMessage(err, '摘要计算失败')}`);
    }
  }

  build() {
    Column({ space: 12 }) {
      Column({ space: 10 }) {
        Text('Base64 / URL 编解码 · MD5 & SHA-256 · UUID')
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().textPrimary)

        TextArea({ placeholder: '输入待编码、解码或哈希的文本...', text: this.rawText })
          .height(80)
          .fontColor(this.palette().textPrimary)
          .placeholderColor(this.palette().textMuted)
          .backgroundColor(this.palette().bgInput)
          .onChange((v: string) => {
            this.rawText = v;
          })

        Row({ space: 6 }) {
          Button('B64编码')
            .layoutWeight(1)
            .height(32)
            .fontSize(11)
            .backgroundColor(this.palette().primaryLight)
            .fontColor(this.palette().primary)
            .onClick(() => {
              this.encodedOutput = toBase64(this.rawText);
            })
          Button('B64解码')
            .layoutWeight(1)
            .height(32)
            .fontSize(11)
            .backgroundColor(this.palette().primaryLight)
            .fontColor(this.palette().primary)
            .onClick(() => {
              this.encodedOutput = fromBase64(this.rawText);
            })
          Button('URL编码')
            .layoutWeight(1)
            .height(32)
            .fontSize(11)
            .backgroundColor(this.palette().bgInput)
            .fontColor(this.palette().textPrimary)
            .onClick(() => {
              this.encodedOutput = encodeURIComponent(this.rawText);
            })
          Button('URL解码')
            .layoutWeight(1)
            .height(32)
            .fontSize(11)
            .backgroundColor(this.palette().bgInput)
            .fontColor(this.palette().textPrimary)
            .onClick(() => {
              try {
                this.encodedOutput = decodeURIComponent(this.rawText);
              } catch (_e) {
                this.encodedOutput = '[错误] 非法 URL 编码串';
              }
            })
        }

        Row({ space: 6 }) {
          Button('MD5')
            .layoutWeight(1)
            .height(34)
            .fontSize(12)
            .backgroundColor(this.palette().primary)
            .fontColor(Color.White)
            .onClick(() => {
              this.computeDigest('MD5', this.rawText);
            })
          Button('SHA-256')
            .layoutWeight(1)
            .height(34)
            .fontSize(12)
            .backgroundColor(this.palette().primary)
            .fontColor(Color.White)
            .onClick(() => {
              this.computeDigest('SHA256', this.rawText);
            })
          Button('生成 UUID')
            .layoutWeight(1)
            .height(34)
            .fontSize(12)
            .backgroundColor(AppColors.BG_TERMINAL)
            .fontColor(AppColors.TEXT_TERMINAL_CYAN)
            .onClick(() => {
              this.encodedOutput = this.generateUuidV4();
              copyToClipboard(this.encodedOutput, '已生成并复制 UUID v4');
            })
        }

        if (this.encodedOutput !== '') {
          Text(this.encodedOutput)
            .width('100%')
            .padding(10)
            .fontSize(12)
            .fontFamily('monospace')
            .fontColor(AppColors.TEXT_TERMINAL_GREEN)
            .backgroundColor(AppColors.BG_TERMINAL)
            .borderRadius(8)
            .onClick(() => {
              copyToClipboard(this.encodedOutput, '已复制转换结果');
            })
        }
      }
      .width('100%')
      .padding(14)
      .backgroundColor(this.palette().bgCard)
      .borderRadius(12)
      .shadow(getCardShadow(this.isDark))
      .alignItems(HorizontalAlign.Start)

      Column({ space: 10 }) {
        Text('Unix 时间戳 ↔ 日期双向互转')
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().textPrimary)

        Row({ space: 8 }) {
          TextInput({ placeholder: '输入10位或13位时间戳', text: this.tsInput })
            .layoutWeight(1)
            .height(38)
            .type(InputType.Number)
            .fontColor(this.palette().textPrimary)
            .placeholderColor(this.palette().textMuted)
            .backgroundColor(this.palette().bgInput)
            .onChange((v: string) => {
              this.tsInput = v;
            })
          Button('转日期')
            .height(38)
            .fontSize(12)
            .backgroundColor(this.palette().primary)
            .fontColor(Color.White)
            .onClick(() => {
              const n: number = parseInt(this.tsInput.trim(), 10);
              if (isNaN(n)) {
                showToast('请输入数字时间戳');
                return;
              }
              const ms: number = this.tsInput.trim().length <= 10 ? n * 1000 : n;
              this.tsOutput = formatTimestamp(ms);
            })
        }
        Text(`对应日期：${this.tsOutput}`)
          .fontSize(12)
          .fontFamily('monospace')
          .fontColor(AppColors.CYAN)

        Row({ space: 8 }) {
          TextInput({ placeholder: 'YYYY-MM-DD HH:mm:ss', text: this.dateInput })
            .layoutWeight(1)
            .height(38)
            .fontColor(this.palette().textPrimary)
            .placeholderColor(this.palette().textMuted)
            .backgroundColor(this.palette().bgInput)
            .onChange((v: string) => {
              this.dateInput = v;
            })
          Button('转秒数')
            .height(38)
            .fontSize(12)
            .backgroundColor(this.palette().primaryLight)
            .fontColor(this.palette().primary)
            .onClick(() => {
              const parsed: number = parseLocalDateTimeMs(this.dateInput);
              if (isNaN(parsed)) {
                showToast('日期格式示例：2026-11-30 14:30:00');
                return;
              }
              this.dateToTsOutput = `${Math.floor(parsed / 1000)}`;
            })
        }
        Text(`对应秒数：${this.dateToTsOutput} s`)
          .fontSize(12)
          .fontFamily('monospace')
          .fontColor(AppColors.CYAN)
      }
      .width('100%')
      .padding(14)
      .backgroundColor(this.palette().bgCard)
      .borderRadius(12)
      .shadow(getCardShadow(this.isDark))
      .alignItems(HorizontalAlign.Start)
    }
  }
}
