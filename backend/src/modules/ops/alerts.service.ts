import { Inject, Injectable, Logger } from '@nestjs/common';
import { ENV, Env } from '../../config/env';

/**
 * Sends operations messages to the team's channel (ALERT_WEBHOOK_URL: Slack,
 * Teams or Discord incoming webhook — the body carries both `text` and
 * `content`). Never throws; without a webhook the message is only logged
 * (it is always in the dashboard's System health page too).
 */
@Injectable()
export class AlertsService {
  private readonly log = new Logger('Alerts');
  constructor(@Inject(ENV) private readonly env: Env) {}

  async send(text: string): Promise<boolean> {
    const line = `Meetedia · ${this.env.NODE_ENV} · ${text}`;
    if (!this.env.ALERT_WEBHOOK_URL) {
      this.log.warn(line);
      return false;
    }
    try {
      const r = await fetch(this.env.ALERT_WEBHOOK_URL, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ text: line, content: line.slice(0, 1900) }), signal: AbortSignal.timeout(8000) });
      return r.ok;
    } catch (e) {
      this.log.warn(`alert not delivered: ${String(e)} — ${line}`);
      return false;
    }
  }
}
