import * as vscode from 'vscode';
import { existsSync, readFileSync } from 'fs';
import { join } from 'path';
import { createHash, randomUUID } from 'crypto';
import WebSocket from 'ws';
import { SidebarContent, SidebarFile } from './sidebarProvider';

export interface BridgeSessionConfig {
	port?: number;
	wsUrl?: string;
	token?: string;
	submissionId?: string;
	projectId?: string;
	homeworkId?: string;
	studentId?: string;
}

export interface SnapshotInput {
	id: string;
	name: string;
	status: string;
	duration?: number;
	exitCode?: number | null;
	workspacePath: string;
	programOutput: { source: string; text: string }[];
	diagnosticOutput: { source: string; text: string }[];
	programOutputTruncated: boolean;
	diagnosticOutputTruncated: boolean;
	sourceFiles: {
		relativePath: string;
		content: string;
		hash: string;
	}[];
	sourceChanges: {
		relativePath: string;
		status: 'added' | 'modified' | 'unchanged' | 'deleted';
		previousHash?: string;
		currentHash?: string;
	}[];
}

interface IncomingSidebarFile {
	id: string;
	name: string;
	type: 'text/plain' | 'application/pdf';
	text?: string;
	base64?: string;
}

export interface PendingSnapshot {
	payload: Record<string, unknown> & { n: number };
	recordId: string;
	workspacePath: string;
}

function hydrateSessionConfig(raw: BridgeSessionConfig): BridgeSessionConfig {
	const config: BridgeSessionConfig = { ...raw };
	if (config.submissionId) {
		const parts = config.submissionId.split('/');
		if (parts.length === 3) {
			config.projectId ??= parts[0];
			config.homeworkId ??= parts[1];
			config.studentId ??= parts[2];
		}
	}
	return config;
}

export class CodeMentorBridge implements vscode.Disposable {
	private ws: WebSocket | undefined;
	private statusBar: vscode.StatusBarItem;
	private watcher: vscode.FileSystemWatcher | undefined;
	private workspaceFoldersListener: vscode.Disposable | undefined;
	private reconnectTimer: NodeJS.Timeout | undefined;
	private snapshotRetryTimer: NodeJS.Timeout | undefined;
	private snapshotCounter = 0;
	private authenticated = false;
	private readonly pendingSnapshots = new Map<number, PendingSnapshot>();
	private currentConfig: BridgeSessionConfig | undefined;
	private currentUrl: string | undefined;
	private disposed = false;
	private onSidebarContent?: (content: SidebarContent) => void;
	private onSnapshotAcknowledged?: (snapshot: PendingSnapshot) => void;

	constructor(
		onSidebarContent?: (content: SidebarContent) => void,
		onSnapshotAcknowledged?: (snapshot: PendingSnapshot) => void
	) {
		this.onSidebarContent = onSidebarContent;
		this.onSnapshotAcknowledged = onSnapshotAcknowledged;

		this.statusBar = vscode.window.createStatusBarItem(
			vscode.StatusBarAlignment.Left,
			100
		);
		this.statusBar.text = '$(plug) CodeMentor: Idle';
		this.statusBar.tooltip = 'Waiting for .codementor/session.json';
		this.statusBar.show();

		this.initWorkspaceWatcher();
		this.tryConnectFromWorkspace();
	}

	private initWorkspaceWatcher() {
		this.watcher = vscode.workspace.createFileSystemWatcher(
			'**/.codementor/session.json'
		);
		this.watcher.onDidCreate(() => this.tryConnectFromWorkspace());
		this.watcher.onDidChange(() => this.tryConnectFromWorkspace());
		this.watcher.onDidDelete(() => this.disconnect());
		this.workspaceFoldersListener =
			vscode.workspace.onDidChangeWorkspaceFolders(() =>
				this.tryConnectFromWorkspace()
			);
	}

	private readSessionConfig(): BridgeSessionConfig | undefined {
		const folders = vscode.workspace.workspaceFolders;
		if (!folders || folders.length === 0) {
			return undefined;
		}

		for (const folder of folders) {
			const sessionPath = join(
				folder.uri.fsPath,
				'.codementor',
				'session.json'
			);
			if (existsSync(sessionPath)) {
				try {
					const raw = readFileSync(sessionPath, 'utf8');
					return hydrateSessionConfig(JSON.parse(raw) as BridgeSessionConfig);
				} catch (err) {
					console.error('CodeMentor: Invalid session.json', err);
				}
			}
		}
		return undefined;
	}

	public tryConnectFromWorkspace() {
		if (this.disposed) return;

		const config = this.readSessionConfig();
		if (!config) {
			this.disconnect();
			this.updateStatus('idle');
			return;
		}

		const url =
			config.wsUrl ??
			(config.port ? `ws://127.0.0.1:${config.port}` : undefined);

		if (!url) {
			this.disconnect();
			console.error('CodeMentor: session.json has no valid bridge port.');
			return;
		}

		const submissionChanged =
			this.currentConfig?.submissionId !== undefined &&
			this.currentConfig.submissionId !== config.submissionId;

		const configChanged =
			this.currentUrl !== url ||
			this.currentConfig?.token !== config.token ||
			this.currentConfig?.submissionId !== config.submissionId;

		if (submissionChanged) {
			this.pendingSnapshots.clear();
			this.snapshotCounter = 0;
			this.updateSnapshotRetry();
		}

		this.currentConfig = config;
		this.currentUrl = url;

		if (
			!configChanged &&
			this.ws &&
			(this.ws.readyState === WebSocket.OPEN ||
				this.ws.readyState === WebSocket.CONNECTING)
		) {
			return;
		}

		if (this.ws) {
			const oldSocket = this.ws;
			this.ws = undefined;
			this.authenticated = false;
			oldSocket.close(4000, 'bridge config changed');
		}

		this.connect(url, config);
	}

	private getPortLabel(url: string): string {
		try {
			return new URL(url).port || url;
		} catch {
			return url;
		}
	}

	private connect(url: string, config: BridgeSessionConfig) {
		this.clearReconnect();
		this.updateStatus('connecting');
		const portLabel = this.getPortLabel(url);
		console.info(`CodeMentor: Connecting to local bridge on port ${portLabel}.`);

		let ws: WebSocket;
		try {
			ws = new WebSocket(url);
		} catch (err) {
			console.error('CodeMentor: Invalid WebSocket URL:', err);
			this.updateStatus('disconnected');
			return;
		}

		this.ws = ws;
		this.authenticated = false;

		ws.on('open', () => {
			if (this.ws !== ws) {
				ws.close();
				return;
			}
			this.sendRaw({
				type: 'hello',
				client: 'codetracker-vscode',
				token: config.token,
				submissionId: config.submissionId,
				projectId: config.projectId,
				homeworkId: config.homeworkId,
			});
		});

		ws.on('message', (data) => {
			if (this.ws !== ws) return;
			try {
				const msg = JSON.parse(data.toString()) as {
					type?: string;
					grade?: string;
					comment?: string;
					text?: string;
					files?: IncomingSidebarFile[];
					n?: number;
				};

				if (msg.type === 'hello_ack') {
					this.authenticated = true;
					this.updateStatus('connected');
					this.flushPendingSnapshots();
				} else if (msg.type === 'snapshot_ack' && Number.isInteger(msg.n)) {
					const pending = this.pendingSnapshots.get(msg.n!);
					if (!pending) return;
					this.pendingSnapshots.delete(msg.n!);
					this.onSnapshotAcknowledged?.(pending);
					this.updateSnapshotRetry();
				} else if (msg.type === 'mentor_comment' && msg.comment) {
					const gradeText = msg.grade ? ` (Grade: ${msg.grade})` : '';
					vscode.window.showInformationMessage(
						`CodeMentor Feedback${gradeText}: ${msg.comment}`
					);
				} else if (msg.type === 'sidebar_content' && this.onSidebarContent) {
					const files: SidebarFile[] = (msg.files ?? []).map((f) => ({
						id: f.id,
						name: f.name,
						type: f.type,
						content:
							f.type === 'application/pdf' && f.base64
								? new Uint8Array(Buffer.from(f.base64, 'base64'))
								: new TextEncoder().encode(f.text ?? ''),
					}));

					this.onSidebarContent({
						text: msg.text ?? '',
						files,
					});
				}
			} catch (err) {
				console.warn('CodeMentor: Failed to parse incoming message', err);
			}
		});

		ws.on('close', (code, reason) => {
			if (this.ws !== ws) return;
			this.authenticated = false;
			console.warn(
				`CodeMentor: Local bridge on port ${portLabel} closed (${code}: ${reason.toString()}).`
			);
			this.updateStatus('disconnected');
			this.scheduleReconnect();
		});

		ws.on('error', (err) => {
			if (this.ws !== ws) return;
			console.warn('CodeMentor WebSocket error:', err.message);
			this.updateStatus('disconnected');
		});
	}

	private scheduleReconnect() {
		if (this.disposed || this.reconnectTimer) return;
		this.reconnectTimer = setTimeout(() => {
			this.reconnectTimer = undefined;
			this.tryConnectFromWorkspace();
		}, 4000);
	}

	private clearReconnect() {
		if (this.reconnectTimer) {
			clearTimeout(this.reconnectTimer);
			this.reconnectTimer = undefined;
		}
	}

	private disconnect() {
		this.clearReconnect();
		if (this.ws) {
			const oldSocket = this.ws;
			this.ws = undefined;
			oldSocket.close();
		}
		this.authenticated = false;
		this.currentConfig = undefined;
		this.currentUrl = undefined;
		this.updateStatus('idle');
	}

	private updateStatus(
		state: 'idle' | 'connecting' | 'connected' | 'disconnected'
	) {
		switch (state) {
			case 'connected':
				this.statusBar.text = '$(record) CodeMentor: Recording';
				this.statusBar.tooltip = 'Connected to CodeMentor desktop app';
				break;
			case 'connecting':
				this.statusBar.text = '$(sync~spin) CodeMentor: Connecting...';
				this.statusBar.tooltip = 'Connecting to CodeMentor desktop app';
				break;
			case 'disconnected':
				this.statusBar.text = '$(debug-disconnect) CodeMentor: Reconnecting';
				this.statusBar.tooltip =
					'Desktop app not reachable — retrying automatically';
				break;
			default:
				this.statusBar.text = '$(plug) CodeMentor: Idle';
				this.statusBar.tooltip =
					'Start an assignment in CodeMentor to begin recording';
		}
	}

	private sendRaw(payload: Record<string, unknown>): boolean {
		if (!this.ws || this.ws.readyState !== WebSocket.OPEN) {
			return false;
		}
		try {
			this.ws.send(JSON.stringify(payload));
			return true;
		} catch (error) {
			console.warn('CodeMentor: Could not send bridge message', error);
			return false;
		}
	}

	private flushPendingSnapshots(): void {
		if (!this.authenticated) return;
		for (const { payload } of this.pendingSnapshots.values()) {
			this.sendRaw(payload);
		}
		this.updateSnapshotRetry();
	}

	private updateSnapshotRetry(): void {
		if (this.pendingSnapshots.size === 0) {
			if (this.snapshotRetryTimer) {
				clearInterval(this.snapshotRetryTimer);
				this.snapshotRetryTimer = undefined;
			}
			return;
		}

		if (this.snapshotRetryTimer) return;
		this.snapshotRetryTimer = setInterval(() => {
			this.flushPendingSnapshots();
		}, 5000);
	}

	public sendExecutionSnapshot(record: SnapshotInput): boolean {
		const changed = record.sourceChanges.filter(
			(c) => c.status !== 'unchanged'
		);
		const filesChanged = changed.map((c) => c.relativePath);
		const fileMap = new Map(
			record.sourceFiles.map((f) => [f.relativePath, f.content])
		);

		const patchLines: string[] = [];
		patchLines.push(
			`# Execution: ${record.name} (${record.status}, ${record.duration ?? 0}ms)`
		);

		if (changed.length === 0) {
			patchLines.push('# No source file changes since last snapshot');
		} else {
			for (const change of changed) {
				patchLines.push(
					`\n--- ${change.status.toUpperCase()}: ${change.relativePath} ---`
				);
				if (change.status === 'deleted') {
					patchLines.push('- (file deleted)');
				} else {
					const content = fileMap.get(change.relativePath) ?? '';
					for (const line of content.split(/\r?\n/)) {
						patchLines.push(`+${line}`);
					}
				}
			}
		}

		if (record.programOutput.length > 0) {
			patchLines.push('\n@@ Program Output @@');
			for (const out of record.programOutput) {
				patchLines.push(`[${out.source}] ${out.text}`);
			}
		}

		if (record.diagnosticOutput.length > 0) {
			patchLines.push('\n@@ Diagnostics & Exceptions @@');
			for (const diag of record.diagnosticOutput) {
				patchLines.push(`[${diag.source}] ${diag.text}`);
			}
		}

		const fullPatch = patchLines.join('\n');
		const maxPatchChars = 48_000;
		const truncated =
			fullPatch.length > maxPatchChars ||
			record.programOutputTruncated ||
			record.diagnosticOutputTruncated;

		const patch =
			fullPatch.length > maxPatchChars
				? `${fullPatch.slice(0, maxPatchChars)}\n... (truncated)`
				: fullPatch;

		this.snapshotCounter += 1;
		const hash = createHash('sha256').update(patch, 'utf8').digest('hex');

		const exitCode =
			record.exitCode !== undefined
				? record.exitCode
				: record.diagnosticOutput.length > 0
					? 1
					: 0;

		const payload = {
			type: 'snapshot',
			n: this.snapshotCounter,
			snapshotId: randomUUID(),
			hash,
			patch,
			filesChanged,
			exitCode,
			truncated,
			ts: new Date().toISOString(),
			homeworkId: this.currentConfig?.homeworkId,
		};

		this.pendingSnapshots.set(this.snapshotCounter, {
			payload,
			recordId: record.id,
			workspacePath: record.workspacePath,
		});
		this.updateSnapshotRetry();
		if (this.authenticated) {
			this.sendRaw(payload);
		}
		return true;
	}

	public sendLiveShareStarted(url: string): boolean {
		if (!this.authenticated) return false;
		return this.sendRaw({
			type: 'liveshare_started',
			url,
			projectId: this.currentConfig?.projectId,
			homeworkId: this.currentConfig?.homeworkId,
		});
	}

	public sendLiveShareEnded(): boolean {
		if (!this.authenticated) return false;
		return this.sendRaw({
			type: 'liveshare_ended',
			projectId: this.currentConfig?.projectId,
			homeworkId: this.currentConfig?.homeworkId,
		});
	}

	public dispose() {
		this.disposed = true;
		this.disconnect();
		if (this.snapshotRetryTimer) {
			clearInterval(this.snapshotRetryTimer);
			this.snapshotRetryTimer = undefined;
		}
		this.watcher?.dispose();
		this.workspaceFoldersListener?.dispose();
		this.statusBar.dispose();
	}
}