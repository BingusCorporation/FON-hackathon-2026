export interface Transport {
  connect(): void;
  send(msg: object): void;
  onMessage(cb: (msg: any) => void): void;
  onStatus(cb: (s: 'connected' | 'disconnected') => void): void;
  dispose(): void;
}