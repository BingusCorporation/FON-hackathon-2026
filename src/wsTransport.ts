import WebSocket from 'ws';
import { Transport } from './transport';

export class WsTransport implements Transport {
  private ws?: WebSocket;
  private retry = 0;
  private timer?: NodeJS.Timeout;
  private disposed = false;
  private msgCb: (m: any) => void = () => {};
  private statusCb: (s: 'connected' | 'disconnected') => void = () => {};

  constructor(
    private port: number,
    private token: string,
    private log: (s: string) => void = () => {},
  ) {}

  onMessage(cb: (m: any) => void) { this.msgCb = cb; }
  onStatus(cb: (s: 'connected' | 'disconnected') => void) { this.statusCb = cb; }

  connect() {
    if (this.disposed) return;
    this.log(`connecting to ws://127.0.0.1:${this.port}`);
    const ws = new WebSocket(`ws://127.0.0.1:${this.port}`);
    this.ws = ws;

    ws.on('open', () => {
      this.log('socket open, sending hello');
      ws.send(JSON.stringify({ type: 'hello', token: this.token, extVersion: '0.0.1' }));
    });

    ws.on('message', (raw: WebSocket.RawData) => {
      let msg: any;
      try {
        msg = JSON.parse(raw.toString());
      } catch {
        this.log('ignored non-JSON message');
        return;
      }
      if (msg.type === 'hello_ack') {
        this.retry = 0;
        this.statusCb('connected');
      }
      this.msgCb(msg);
    });

    ws.on('close', (code: number, reason: Buffer) => {
      this.log(`closed, code = ${code}, reason = ${reason.toString()}`);
      this.statusCb('disconnected');
      if (code === 4001 || this.disposed) return; // bad token: don't hammer
      const delay = Math.min(1000 * 2 ** this.retry++, 15000);
      this.log(`retrying in ${delay} ms`);
      this.timer = setTimeout(() => this.connect(), delay);
    });

    ws.on('error', (e: Error) => {
      this.log(`socket error: ${e.message}`); // 'close' follows
    });
  }

  send(msg: object) {
    if (this.ws?.readyState === WebSocket.OPEN) {
      this.ws.send(JSON.stringify(msg));
    } else {
      this.log('send skipped: socket not open');
    }
  }

  dispose() {
    this.disposed = true;
    clearTimeout(this.timer);
    this.ws?.close();
  }
}