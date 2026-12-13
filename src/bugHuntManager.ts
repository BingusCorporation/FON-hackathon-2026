import * as vscode from 'vscode';
import { existsSync, readFileSync, writeFileSync } from 'fs';
import { basename, join } from 'path';

export interface BugHuntManifest {
	enabled: boolean;
	language: string;
	title: string;
	symptom: string;
	targetFile: string;
	salt: string;
	answerHash: string;
	hint: string;
	maxAttempts: number;
}

export interface BugHuntProgress {
	solved: boolean;
	solvedLine?: number;
	attempts: number;
	wrongLines: number[];
	hintUnlocked: boolean;
	solvedAt?: string;
}

export interface BugHuntPublicState {
	active: boolean;
	title: string;
	symptom: string;
	targetFile: string;
	hint?: string;
	maxAttempts: number;
	attempts: number;
	solved: boolean;
	solvedLine?: number;
	wrongLines: number[];
	lastMessage?: string;
	lastResult?: 'correct' | 'wrong' | 'info';
}

/**
 * Dual-seed 32-bit FNV-1a hex digest — matches BugHuntConfig.hashBugHuntAnswer in Dart.
 */
export function hashBugHuntAnswer(
	targetFile: string,
	line: number,
	salt: string
): string {
	const normalized = `${targetFile.trim().toLowerCase()}:${line}:${salt}`;
	const bytes = Buffer.from(normalized, 'utf8');

	let h1 = 0x811c9dc5;
	let h2 = 0x9e3779b9;
	for (const b of bytes) {
		h1 = Math.imul(h1 ^ b, 0x01000193) >>> 0;
		h2 = Math.imul(h2 ^ b, 0x01000193) >>> 0;
	}

	return (
		h1.toString(16).padStart(8, '0') + h2.toString(16).padStart(8, '0')
	);
}

export class BugHuntManager implements vscode.Disposable {
	private manifest?: BugHuntManifest;
	private workspaceRoot?: string;
	private progress: BugHuntProgress = {
		solved: false,
		attempts: 0,
		wrongLines: [],
		hintUnlocked: false,
	};
	private lastMessage?: string;
	private lastResult?: 'correct' | 'wrong' | 'info';

	private readonly _onDidChange = new vscode.EventEmitter<BugHuntPublicState>();
	public readonly onDidChange = this._onDidChange.event;
	private readonly disposables: vscode.Disposable[] = [];

	constructor(private readonly context: vscode.ExtensionContext) {
		this.reload();

		const watcher = vscode.workspace.createFileSystemWatcher(
			'**/.codementor/bughunt.json'
		);
		this.disposables.push(
			watcher,
			watcher.onDidCreate(() => this.reload()),
			watcher.onDidChange(() => this.reload()),
			watcher.onDidDelete(() => this.reload()),
			vscode.workspace.onDidChangeWorkspaceFolders(() => this.reload())
		);
	}

	public reload(): void {
		const folders = vscode.workspace.workspaceFolders ?? [];
		this.manifest = undefined;
		this.workspaceRoot = undefined;

		for (const folder of folders) {
			const manifestPath = join(
				folder.uri.fsPath,
				'.codementor',
				'bughunt.json'
			);
			if (!existsSync(manifestPath)) continue;
			try {
				const raw = JSON.parse(
					readFileSync(manifestPath, 'utf8')
				) as Partial<BugHuntManifest>;
				if (raw.enabled && raw.answerHash && raw.salt && raw.targetFile) {
					this.manifest = {
						enabled: true,
						language: raw.language ?? 'python',
						title: raw.title ?? 'Bug Hunt',
						symptom: raw.symptom ?? 'Find the culprit line causing the bug.',
						targetFile: raw.targetFile,
						salt: raw.salt,
						answerHash: raw.answerHash,
						hint: raw.hint ?? '',
						maxAttempts: raw.maxAttempts ?? 5,
					};
					this.workspaceRoot = folder.uri.fsPath;
					break;
				}
			} catch {
				// Ignore malformed manifest
			}
		}

		if (this.manifest && this.workspaceRoot) {
			const key = this.storageKey();
			this.progress = this.context.workspaceState.get<BugHuntProgress>(key, {
				solved: false,
				attempts: 0,
				wrongLines: [],
				hintUnlocked: false,
			});
		} else {
			this.progress = {
				solved: false,
				attempts: 0,
				wrongLines: [],
				hintUnlocked: false,
			};
		}

		this.lastMessage = undefined;
		this.lastResult = undefined;
		this._onDidChange.fire(this.getState());
	}

	public isActive(): boolean {
		return this.manifest !== undefined;
	}

	public getTargetFilePath(): string | undefined {
		if (!this.manifest || !this.workspaceRoot) return undefined;
		const full = join(this.workspaceRoot, this.manifest.targetFile);
		return existsSync(full) ? full : undefined;
	}

	public getState(): BugHuntPublicState {
		if (!this.manifest) {
			return {
				active: false,
				title: '',
				symptom: '',
				targetFile: '',
				maxAttempts: 5,
				attempts: 0,
				solved: false,
				wrongLines: [],
			};
		}

		return {
			active: true,
			title: this.manifest.title,
			symptom: this.manifest.symptom,
			targetFile: this.manifest.targetFile,
			hint:
				this.progress.hintUnlocked && this.manifest.hint
					? this.manifest.hint
					: undefined,
			maxAttempts: this.manifest.maxAttempts,
			attempts: this.progress.attempts,
			solved: this.progress.solved,
			solvedLine: this.progress.solvedLine,
			wrongLines: this.progress.wrongLines,
			lastMessage: this.lastMessage,
			lastResult: this.lastResult,
		};
	}

	public async unlockHint(): Promise<BugHuntPublicState> {
		if (!this.manifest) return this.getState();
		this.progress.hintUnlocked = true;
		await this.saveProgress();
		const state = this.getState();
		this._onDidChange.fire(state);
		return state;
	}

	public async submitGuess(
		fileNameOrPath: string,
		line: number
	): Promise<BugHuntPublicState> {
		if (!this.manifest) return this.getState();
		if (this.progress.solved) {
			this.lastResult = 'correct';
			this.lastMessage = `Already solved! Culprit was line ${this.progress.solvedLine}. Now fix the code and re-run to verify!`;
			const state = this.getState();
			this._onDidChange.fire(state);
			return state;
		}

		const guessedFile = basename(fileNameOrPath);
		const targetFile = basename(this.manifest.targetFile);

		if (guessedFile.toLowerCase() !== targetFile.toLowerCase()) {
			this.lastResult = 'wrong';
			this.lastMessage = `The bug is inside ${this.manifest.targetFile}, not ${guessedFile}.`;
			const state = this.getState();
			this._onDidChange.fire(state);
			return state;
		}

		this.progress.attempts += 1;
		const guessHash = hashBugHuntAnswer(
			this.manifest.targetFile,
			line,
			this.manifest.salt
		);

		if (guessHash === this.manifest.answerHash) {
			this.progress.solved = true;
			this.progress.solvedLine = line;
			this.progress.solvedAt = new Date().toISOString();
			this.lastResult = 'correct';
			this.lastMessage = `Bug caught on line ${line} in ${this.progress.attempts} attempt(s)! Now fix it and re-run to prove the fix works.`;
			await this.saveProgress();
			this.writeResultFile();

			void vscode.window.showInformationMessage(
				`Bug Hunt Solved! You caught the culprit on ${targetFile}:${line} in ${this.progress.attempts} attempt(s).`
			);
		} else {
			if (!this.progress.wrongLines.includes(line)) {
				this.progress.wrongLines.push(line);
			}
			if (this.progress.attempts >= 2 && this.manifest.hint) {
				this.progress.hintUnlocked = true;
			}
			this.lastResult = 'wrong';
			const remaining = Math.max(
				0,
				this.manifest.maxAttempts - this.progress.attempts
			);
			this.lastMessage =
				remaining > 0
					? `Not line ${line}. Step through the variables closely! (${remaining} attempt${remaining === 1 ? '' : 's'} left)`
					: `Not line ${line}. Keep investigating with the hint and visualizer!`;
			await this.saveProgress();
		}

		const state = this.getState();
		this._onDidChange.fire(state);
		return state;
	}

	private storageKey(): string {
		return `codetracker.bughunt.${this.manifest?.answerHash ?? 'none'}`;
	}

	private async saveProgress(): Promise<void> {
		if (!this.manifest) return;
		await this.context.workspaceState.update(this.storageKey(), this.progress);
	}

	private writeResultFile(): void {
		if (!this.workspaceRoot || !this.manifest) return;
		try {
			const resultPath = join(
				this.workspaceRoot,
				'.codementor',
				'bughunt_result.json'
			);
			writeFileSync(
				resultPath,
				JSON.stringify(
					{
						title: this.manifest.title,
						targetFile: this.manifest.targetFile,
						solved: this.progress.solved,
						solvedLine: this.progress.solvedLine,
						attempts: this.progress.attempts,
						hintUsed: this.progress.hintUnlocked,
						solvedAt: this.progress.solvedAt,
					},
					null,
					2
				),
				'utf8'
			);
		} catch {
			// Ignore disk write failures
		}
	}

	public dispose(): void {
		this._onDidChange.dispose();
		for (const d of this.disposables) {
			d.dispose();
		}
	}
}