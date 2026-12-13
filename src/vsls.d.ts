declare module 'vsls' {
	export function getApi(): Promise<LiveShareApi | null>;

	export interface LiveShareSession {
		id?: string | null;
		role?: number;
		access?: number;
		user?: unknown;
		[key: string]: unknown;
	}

	export interface LiveShareApi {
		session: LiveShareSession | null;
		peers: unknown[];

		share(options?: {
			access?: number;
			suppressNotification?: boolean;
		}): Promise<import('vscode').Uri | null>;
		end(): Promise<void>;

		onDidChangeSession(listener: () => void): { dispose(): void };
		onDidChangePeers(listener: () => void): { dispose(): void };
	}
}