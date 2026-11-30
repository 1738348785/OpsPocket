import { mediaquery } from '@kit.ArkUI';

export const BREAKPOINT_KEY: string = 'currentBreakpoint';

export function isWideScreen(bp: string): boolean {
  return bp === 'md' || bp === 'lg';
}

export class BreakpointSystem {
  private static instance: BreakpointSystem | null = null;
  private smListener: mediaquery.MediaQueryListener | null = null;
  private mdListener: mediaquery.MediaQueryListener | null = null;
  private lgListener: mediaquery.MediaQueryListener | null = null;

  private constructor() {}

  static getInstance(): BreakpointSystem {
    if (BreakpointSystem.instance === null) {
      BreakpointSystem.instance = new BreakpointSystem();
    }
    return BreakpointSystem.instance;
  }

  private updateBreakpoint(bp: string): void {
    const current: string | undefined = AppStorage.get<string>(BREAKPOINT_KEY);
    if (current !== bp) {
      AppStorage.setOrCreate<string>(BREAKPOINT_KEY, bp);
    }
  }

  private onSmChange = (result: mediaquery.MediaQueryResult): void => {
    if (result.matches) {
      this.updateBreakpoint('sm');
    }
  };

  private onMdChange = (result: mediaquery.MediaQueryResult): void => {
    if (result.matches) {
      this.updateBreakpoint('md');
    }
  };

  private onLgChange = (result: mediaquery.MediaQueryResult): void => {
    if (result.matches) {
      this.updateBreakpoint('lg');
    }
  };

  register(): void {
    this.unregister();
    this.smListener = mediaquery.matchMediaSync('(width < 600vp)');
    this.mdListener = mediaquery.matchMediaSync('(600vp <= width) and (width < 840vp)');
    this.lgListener = mediaquery.matchMediaSync('(840vp <= width)');

    if (this.smListener.matches) {
      this.updateBreakpoint('sm');
    } else if (this.mdListener.matches) {
      this.updateBreakpoint('md');
    } else if (this.lgListener.matches) {
      this.updateBreakpoint('lg');
    }

    this.smListener.on('change', this.onSmChange);
    this.mdListener.on('change', this.onMdChange);
    this.lgListener.on('change', this.onLgChange);
  }

  unregister(): void {
    if (this.smListener !== null) {
      this.smListener.off('change', this.onSmChange);
      this.smListener = null;
    }
    if (this.mdListener !== null) {
      this.mdListener.off('change', this.onMdChange);
      this.mdListener = null;
    }
    if (this.lgListener !== null) {
      this.lgListener.off('change', this.onLgChange);
      this.lgListener = null;
    }
  }
}
