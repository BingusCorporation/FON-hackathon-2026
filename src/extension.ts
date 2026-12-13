import * as vscode from 'vscode';
import { createHash } from 'crypto';
import { existsSync } from 'fs';
import { basename, extname, isAbsolute, join, relative } from 'path';
import * as vsls from 'vsls';
import { CodeMentorBridge } from './codementorBridge';
import { SidebarProvider } from './sidebarProvider';
import {
	DapTraceManager,
	detectLanguageFromDebugType,
	isInternalTraceSession,
} from './dapTracer';
import { CodeVisualizerPanel, VisualizerTarget } from './codeVisualizerPanel';
import { BugHuntManager } from './bugHuntManager';

let isLiveShareActive = false;

function isLiveShareSessionActive(session: unknown): boolean {
	if (!session || typeof session !== 'object') return false;
	const s = session as { id?: unknown; role?: unknown };
	const hasId = typeof s.id === 'string' && s.id.trim().length > 0;
	const hasRole = typeof s.role === 'number' && s.role !== 0;
	return hasId || hasRole;
}

function isPythonFilePath(filePath: string | undefined): filePath is string {
	if (!filePath) return false;
	const lower = filePath.toLowerCase();
	return (lower.endsWith('.py') || lower.endsWith('.pyw')) && existsSync(filePath);
}

function resolveEntryFileForDebugSession(
	session: vscode.DebugSession,
	workspaceFolder: vscode.WorkspaceFolder | undefined
): string | undefined {
	const rawProgram =
		typeof session.configuration?.program === 'string'
			? session.configuration.program
			: undefined;

	if (rawProgram && rawProgram.trim().length > 0) {
		const candidate =
			workspaceFolder && !isAbsolute(rawProgram)
				? join(workspaceFolder.uri.fsPath, rawProgram)
				: rawProgram;
		if (existsSync(candidate)) {
			const ext = extname(candidate).toLowerCase();
			if (
				ext === '.py' ||
				ext === '.pyw' ||
				ext === '.js' ||
				ext === '.ts' ||
				ext === '.cpp' ||
				ext === '.c' ||
				ext === '.cs' ||
				ext === '.java'
			) {
				return candidate;
			}
		}
	}

	const activeFile = vscode.window.activeTextEditor?.document.uri.fsPath;
	if (activeFile && existsSync(activeFile)) {
		return activeFile;
	}
	return undefined;
}

function resolvePythonFileFromCommandLine(
	commandLine: string,
	cwd: string | undefined
): string | undefined {
	if (!/\b(python3?|py)\b/i.test(commandLine)) return undefined;
	const matches = commandLine.match(
		/(?:"([^"]+\.pyw?)"|'([^']+\.pyw?)'|(\S+\.pyw?))/gi
	);
	if (matches) {
		for (const raw of matches) {
			const cleaned = raw.replace(/^["']|["']$/g, '');
			const candidate = isAbsolute(cleaned)
				? cleaned
				: cwd
					? join(cwd, cleaned)
					: vscode.workspace.workspaceFolders?.[0]
						? join(vscode.workspace.workspaceFolders[0].uri.fsPath, cleaned)
						: cleaned;
			if (isPythonFilePath(candidate)) {
				return candidate;
			}
		}
	}

	const activeFile = vscode.window.activeTextEditor?.document.uri.fsPath;
	return isPythonFilePath(activeFile) ? activeFile : undefined;
}

interface CapturedOutputLine {
	source: string;
	text: string;
}

interface ExecutionRecord {
	id: string;
	name: string;
	type: string;
	workspace: string;

	startTime: string;
	endTime?: string;
	duration?: number;

	status: 'running' | 'completed' | 'stopped' | 'crashed' | 'unknown';

	programOutput: CapturedOutputLine[];
	diagnosticOutput: CapturedOutputLine[];

	programOutputTruncated: boolean;
	diagnosticOutputTruncated: boolean;

	workspacePath: string;
	workingDirectory?: string;
	sourceFiles: SourceFile[];
	sourceChanges: SourceChange[];
}

interface SourceFile {
	path: string;
	relativePath: string;
	language: string;

	content: string;
	documentVersion: number;
	isDirty: boolean;

	hash: string;
}

interface SourceChange {
	path: string;
	relativePath: string;

	status: 'added' | 'modified' | 'unchanged' | 'deleted';

	previousHash?: string;
	currentHash?: string;
}

interface BuildAttempt {
	name: string;
	source: string;

	startTime: string;
	endTime?: string;
	duration?: number;

	exitCode?: number;
	status: 'running' | 'succeeded' | 'failed' | 'unknown';

	diagnostics: CapturedOutputLine[];
	diagnosticsTruncated: boolean;

	knownDiagnostics: Set<string>;
}

interface OutputBuffers {
	stdout: string;
	stderr: string;
	diagnostic: string;
}

function calculateHash(content: string): string {
	return createHash('sha256').update(content, 'utf8').digest('hex');
}

const TRACKED_EXTENSIONS = new Set([
	'.cs', '.csx', '.csproj', '.sln', '.slnx', '.props', '.targets',
	'.c', '.h', '.cpp', '.hpp', '.cc', '.hh',
	'.py', '.pyw',
	'.js', '.jsx', '.ts', '.tsx',
	'.java', '.kt', '.go', '.rs', '.php', '.rb', '.swift', '.dart', '.fs', '.vb',
	'.html', '.css', '.scss',
	'.json', '.jsonc', '.xml', '.yaml', '.yml', '.toml', '.ini', '.cfg', '.properties',
	'.sql', '.sh', '.ps1', '.bat',
]);

const TRACKED_FILENAMES = new Set([
	'Dockerfile',
	'Makefile',
	'.editorconfig',
	'.gitignore',
]);

const EXCLUDED_DIRECTORIES =
	'**/{.git,.codementor,.vscode,node_modules,bin,obj,dist,out,.vscode-test,coverage}/**';

function isTrackableFile(uri: vscode.Uri): boolean {
	const normalized = uri.fsPath.replace(/\\/g, '/');
	if (
		normalized.includes('/.codementor/') ||
		normalized.includes('/.vscode/')
	) {
		return false;
	}

	return (
		TRACKED_EXTENSIONS.has(extname(uri.fsPath).toLowerCase()) ||
		TRACKED_FILENAMES.has(basename(uri.fsPath))
	);
}

function resolveWorkspaceFolder(
	session: vscode.DebugSession
): vscode.WorkspaceFolder | undefined {
	if (session.workspaceFolder) {
		return session.workspaceFolder;
	}
	const activeUri = vscode.window.activeTextEditor?.document.uri;
	if (activeUri) {
		const activeFolder = vscode.workspace.getWorkspaceFolder(activeUri);
		if (activeFolder) return activeFolder;
	}
	return vscode.workspace.workspaceFolders?.[0];
}

async function collectSourceFiles(
	workspaceFolder: vscode.WorkspaceFolder
): Promise<SourceFile[]> {
	const discoveredUris = await vscode.workspace.findFiles(
		new vscode.RelativePattern(workspaceFolder, '**/*'),
		EXCLUDED_DIRECTORIES
	);

	const files = new Map<string, vscode.Uri>();
	for (const uri of discoveredUris) {
		if (isTrackableFile(uri)) {
			files.set(uri.toString(), uri);
		}
	}

	for (const document of vscode.workspace.textDocuments) {
		if (document.uri.scheme !== 'file' || !isTrackableFile(document.uri)) {
			continue;
		}
		const documentWorkspace = vscode.workspace.getWorkspaceFolder(document.uri);
		if (documentWorkspace?.uri.toString() !== workspaceFolder.uri.toString()) {
			continue;
		}
		files.set(document.uri.toString(), document.uri);
	}

	const sourceFiles = await Promise.all(
		Array.from(files.values()).map(async (uri) => {
			const document = await vscode.workspace.openTextDocument(uri);
			const content = document.getText();
			const relativePath = relative(
				workspaceFolder.uri.fsPath,
				uri.fsPath
			).replace(/\\/g, '/');

			return {
				path: uri.fsPath,
				relativePath,
				language: document.languageId,
				content,
				documentVersion: document.version,
				isDirty: document.isDirty,
				hash: calculateHash(content),
			};
		})
	);

	return sourceFiles.sort((a, b) =>
		a.relativePath.localeCompare(b.relativePath)
	);
}

const DEBUGGER_NOISE_PATTERNS: RegExp[] = [
	/^=thread-group-/i,
	/^=library-/i,
	/^=cmd-param-changed,/i,
	/^Stopped due to shared library event/i,
	/^Breakpoint \d+,/i,
	/^\d+\t/,
	/^GNU gdb\b/i,
	/^Copyright \(C\)/i,
	/^License GPLv3/i,
	/^This is free software:/i,
	/^There is NO WARRANTY/i,
	/^Type "show (copying|warranty|configuration)"/i,
	/^This GDB was configured as/i,
	/^For bug reporting instructions/i,
	/^<https?:\/\/www\.gnu\.org\/software\/gdb/i,
	/^Find the GDB manual/i,
	/^\s*<https?:\/\/www\.gnu\.org\/software\/gdb\/documentation/i,
	/^For help, type "help"/i,
	/^Type "apropos word"/i,
	/^Loaded '.*'\.\s*Symbols loaded\./i,
	/^Loaded '.*'\.\s*Cannot find or open/i,
	/^The program '.*' has exited with code/i,
	/^\[Thread debugging using libthread_db/i,
	/^Using host libthread_db library/i,
	/^\[Inferior \d+ \(process \d+\) exited/i,
	/^Warning: Debuggee TargetArchitecture/i,
];

function isDebuggerNoise(line: string): boolean {
	const trimmed = line.trim();
	if (trimmed.length === 0) return true;
	return DEBUGGER_NOISE_PATTERNS.some((pattern) => pattern.test(trimmed));
}

function captureOutput(
	record: ExecutionRecord,
	buffers: OutputBuffers,
	bucket: 'stdout' | 'stderr' | 'diagnostic',
	source: string,
	chunk: string
) {
	const target =
		bucket === 'diagnostic' ? record.diagnosticOutput : record.programOutput;

	buffers[bucket] += chunk;
	const lines = buffers[bucket].split(/\r\n|\r|\n/);
	buffers[bucket] = lines.pop() ?? '';

	for (const line of lines) {
		if (isDebuggerNoise(line)) continue;
		if (target.length < 60) {
			target.push({ source, text: line });
		} else if (bucket === 'diagnostic') {
			record.diagnosticOutputTruncated = true;
		} else {
			record.programOutputTruncated = true;
		}
	}
}

function captureDiagnostic(
	record: ExecutionRecord,
	source: string,
	text: string
) {
	if (record.diagnosticOutput.length < 100) {
		record.diagnosticOutput.push({ source, text });
	} else {
		record.diagnosticOutputTruncated = true;
	}
}

function getDiagnosticKey(
	uri: vscode.Uri,
	diagnostic: vscode.Diagnostic
): string {
	return JSON.stringify([
		uri.toString(),
		diagnostic.range.start.line,
		diagnostic.range.start.character,
		diagnostic.range.end.line,
		diagnostic.range.end.character,
		diagnostic.severity,
		diagnostic.source,
		String(diagnostic.code ?? ''),
		diagnostic.message,
	]);
}

const LIVE_SHARE_EXTENSION_ID = 'ms-vsliveshare.vsliveshare';
const LIVE_SHARE_SIGNED_IN_KEY = 'codementor.liveShareSignedIn';

async function ensureLiveShareInstalled(): Promise<vsls.LiveShareApi | null> {
	let ext = vscode.extensions.getExtension(LIVE_SHARE_EXTENSION_ID);

	if (!ext) {
		await vscode.window.withProgress(
			{
				location: vscode.ProgressLocation.Notification,
				title: 'CodeMentor: Installing VS Code Live Share...',
				cancellable: false,
			},
			async () => {
				await vscode.commands.executeCommand(
					'workbench.extensions.installExtension',
					LIVE_SHARE_EXTENSION_ID
				);
			}
		);
		ext = vscode.extensions.getExtension(LIVE_SHARE_EXTENSION_ID);
	}

	if (ext && !ext.isActive) {
		await ext.activate();
	}

	return vsls.getApi();
}

export function activate(context: vscode.ExtensionContext) {
	console.log('CodeTracker is now active!');
	const output = vscode.window.createOutputChannel('CodeMentor');
	context.subscriptions.push(output);

	let liveShareApi: vsls.LiveShareApi | null = null;
	let activeLiveShareUrl: string | null = null;

	const bugHuntManager = new BugHuntManager(context);
	const dapTracer = new DapTraceManager();
	const visualizerPanel = new CodeVisualizerPanel(dapTracer, bugHuntManager);
	let lastVisualizerTarget: VisualizerTarget | undefined;
	const sessionVisualizerTargets = new Map<string, VisualizerTarget>();

	const visualizerStatusBar = vscode.window.createStatusBarItem(
		vscode.StatusBarAlignment.Left,
		99
	);
	visualizerStatusBar.command = 'codetracker.openCodeVisualizer';
	visualizerStatusBar.tooltip = 'Open step-by-step Code Visualizer';

	const sidebarProvider = new SidebarProvider(
		() => {
			void signInToLiveShare();
		},
		() => {
			void startLiveShareForMentor();
		},
		() => {
			void openCodeVisualizer();
		}
	);
	sidebarProvider.setLiveShareSignedIn(
		context.globalState.get<boolean>(LIVE_SHARE_SIGNED_IN_KEY, false)
	);
	sidebarProvider.setBugHuntState(bugHuntManager.getState());

	const bugHuntSub = bugHuntManager.onDidChange((state) => {
		sidebarProvider.setBugHuntState(state);
	});

	// If VS Code opens a Bug Hunt workspace with no editor focused yet, open the broken file automatically
	const bugHuntFile = bugHuntManager.getTargetFilePath();
	if (bugHuntFile && !vscode.window.activeTextEditor) {
		void vscode.workspace
			.openTextDocument(bugHuntFile)
			.then((doc) => vscode.window.showTextDocument(doc));
	}

	function handleRunCompletedForVisualizer(target: VisualizerTarget) {
		lastVisualizerTarget = target;
		sidebarProvider.setVisualizerTarget({
			displayName: target.displayName,
			language: target.language,
		});
		visualizerStatusBar.text = `$(eye) Visualize: ${target.displayName} (${target.language})`;
		visualizerStatusBar.show();

		if (visualizerPanel.isOpen()) {
			void visualizerPanel.refreshIfOpen(target);
		}
	}

	async function openCodeVisualizer(): Promise<void> {
		let target = lastVisualizerTarget;

		if (!target) {
			const activeFile = vscode.window.activeTextEditor?.document.uri.fsPath;
			const fallbackPy =
				(isPythonFilePath(activeFile) ? activeFile : undefined) ??
				(isPythonFilePath(bugHuntManager.getTargetFilePath())
					? bugHuntManager.getTargetFilePath()
					: undefined);

			if (fallbackPy) {
				target = {
					kind: 'python',
					filePath: fallbackPy,
					displayName: basename(fallbackPy),
					language: 'Python',
				};
			}
		}

		if (!target) {
			vscode.window.showInformationMessage(
				'Run your code once (F5 / Debug for C++, C#, Java, JS, or Run for Python) to launch the Code Visualizer.'
			);
			return;
		}

		await vscode.workspace.saveAll(false);
		await visualizerPanel.show(target);
	}

	const openVisualizerCommand = vscode.commands.registerCommand(
		'codetracker.openCodeVisualizer',
		() => openCodeVisualizer()
	);

	const reportBugHuntLineCommand = vscode.commands.registerCommand(
		'codetracker.reportBugHuntLine',
		async () => {
			if (!bugHuntManager.isActive()) {
				vscode.window.showInformationMessage(
					'No active Bug Hunt in this workspace.'
				);
				return;
			}
			const editor = vscode.window.activeTextEditor;
			if (!editor) return;
			const line = editor.selection.active.line + 1;
			const state = await bugHuntManager.submitGuess(
				editor.document.uri.fsPath,
				line
			);
			if (state.lastMessage && !state.solved) {
				vscode.window.showWarningMessage(state.lastMessage);
			}
		}
	);

	// Detect Python runs executed via VS Code's integrated terminal ("Run Python File")
	const windowWithShellExec = vscode.window as unknown as {
		onDidEndTerminalShellExecution?: (
			listener: (event: {
				execution?: {
					commandLine?: { value?: string };
					cwd?: vscode.Uri;
				};
			}) => void
		) => vscode.Disposable;
	};
	const terminalExecListener =
		typeof windowWithShellExec.onDidEndTerminalShellExecution === 'function'
			? windowWithShellExec.onDidEndTerminalShellExecution((event) => {
					const cmd = event.execution?.commandLine?.value ?? '';
					const cwd = event.execution?.cwd?.fsPath;
					const pyFile = resolvePythonFileFromCommandLine(cmd, cwd);
					if (pyFile) {
						handleRunCompletedForVisualizer({
							kind: 'python',
							filePath: pyFile,
							displayName: basename(pyFile),
							language: 'Python',
						});
					}
				})
			: undefined;

	context.subscriptions.push(
		bugHuntManager,
		bugHuntSub,
		dapTracer,
		visualizerPanel,
		visualizerStatusBar,
		openVisualizerCommand,
		reportBugHuntLineCommand,
		...(terminalExecListener ? [terminalExecListener] : []),
		vscode.window.registerWebviewViewProvider(
			'codetracker.sidebar',
			sidebarProvider
		)
	);

	const bridge = new CodeMentorBridge(
		(content) => {
			sidebarProvider.updateContent(content);
		},
		(snapshot) => {
			output.appendLine(
				`Snapshot ${snapshot.payload.n} saved by the CodeMentor app.`
			);
			if (snapshot.workspacePath === 'Unknown') return;
			void acknowledgeExecution(
				vscode.Uri.file(snapshot.workspacePath).toString(),
				snapshot.recordId
			)
				.then((acknowledged) => {
					if (!acknowledged) {
						console.warn(
							`CodeMentor: Could not acknowledge snapshot ${snapshot.recordId}`
						);
					}
				})
				.catch((error: unknown) => {
					console.error(
						`CodeMentor: Failed to persist snapshot acknowledgement: ${String(error)}`
					);
				});
		}
	);

	async function signInToLiveShare(): Promise<void> {
		try {
			if (!liveShareApi) {
				liveShareApi = await ensureLiveShareInstalled();
			}
			if (!liveShareApi) {
				vscode.window.showWarningMessage(
					'Live Share was installed. Please reload VS Code, then sign in again.'
				);
				return;
			}

			await vscode.commands.executeCommand('liveshare.signin');
			await context.globalState.update(LIVE_SHARE_SIGNED_IN_KEY, true);
			sidebarProvider.setLiveShareSignedIn(true);
		} catch (error) {
			await context.globalState.update(LIVE_SHARE_SIGNED_IN_KEY, false);
			sidebarProvider.setLiveShareSignedIn(false);
			vscode.window.showErrorMessage(
				`Failed to sign in to Live Share: ${String(error)}`
			);
		}
	}

	async function startLiveShareForMentor(): Promise<void> {
		try {
			if (!liveShareApi) {
				liveShareApi = await ensureLiveShareInstalled();
			}
			if (!liveShareApi) {
				vscode.window.showWarningMessage(
					'Live Share was installed. Please reload VS Code once and click Share again.'
				);
				return;
			}

			let shareUri: vscode.Uri | null = null;
			if (
				isLiveShareSessionActive(liveShareApi.session) &&
				activeLiveShareUrl
			) {
				shareUri = vscode.Uri.parse(activeLiveShareUrl);
			} else {
				shareUri = await liveShareApi.share({ suppressNotification: true });
			}

			if (!shareUri) {
				sidebarProvider.setLiveShareSignedIn(false);
				await context.globalState.update(LIVE_SHARE_SIGNED_IN_KEY, false);
				vscode.window.showWarningMessage(
					'Could not start Live Share. Click "Sign in to Live Share" and try again.'
				);
				return;
			}

			await context.globalState.update(LIVE_SHARE_SIGNED_IN_KEY, true);
			sidebarProvider.setLiveShareSignedIn(true);
			activeLiveShareUrl = shareUri.toString();
			sidebarProvider.setLiveShareActive(true);

			const sent = bridge.sendLiveShareStarted(activeLiveShareUrl);
			if (sent) {
				vscode.window.showInformationMessage(
					'Live Share started! Your mentor has been notified.'
				);
			} else {
				vscode.window.showWarningMessage(
					'Live Share started, but the CodeMentor desktop app is not connected. Reopen the assignment in CodeMentor and resend the link.'
				);
			}
		} catch (error) {
			vscode.window.showErrorMessage(
				`Failed to start Live Share: ${String(error)}`
			);
		}
	}

	void (async () => {
		try {
			liveShareApi = await ensureLiveShareInstalled();
			if (!liveShareApi) {
				output.appendLine(
					'Live Share API unavailable. Source tracking remains active.'
				);
				return;
			}

			const syncLiveShareState = () => {
				const active = isLiveShareSessionActive(liveShareApi?.session);
				const wasActive = isLiveShareActive;
				isLiveShareActive = active;
				sidebarProvider.setLiveShareActive(active);

				if (wasActive !== active) {
					output.appendLine(
						active
							? 'Live Share active — source tracking suspended.'
							: 'Live Share ended — source tracking resumed.'
					);
				}

				if (wasActive && !active) {
					activeLiveShareUrl = null;
					bridge.sendLiveShareEnded();
				}
			};

			context.subscriptions.push(
				liveShareApi.onDidChangeSession(syncLiveShareState),
				liveShareApi.onDidChangePeers(syncLiveShareState)
			);
			syncLiveShareState();
		} catch (err) {
			console.warn('Live Share setup warning:', err);
		}
	})();

	const shareWithMentorCommand = vscode.commands.registerCommand(
		'codetracker.shareWithMentor',
		() => startLiveShareForMentor()
	);

	let lastBuildExitCode: number | undefined;

	const activeSessions = new Map<string, ExecutionRecord>();
	const executionHistory: ExecutionRecord[] = [];
	const sourceSnapshotPromises = new Map<string, Promise<void>>();

	const acknowledgedHashesStorageKey = 'codetracker.acknowledgedHashes';
	type StoredAcknowledgedHashes = Record<string, Record<string, string>>;

	const storedHashes = context.globalState.get<StoredAcknowledgedHashes>(
		acknowledgedHashesStorageKey,
		{}
	);
	const lastAcknowledgedHashes = new Map<string, Map<string, string>>();

	for (const [workspaceKey, hashes] of Object.entries(storedHashes)) {
		if (
			typeof hashes !== 'object' ||
			hashes === null ||
			Array.isArray(hashes)
		) {
			continue;
		}
		const workspaceHashes = new Map<string, string>();
		for (const [relativePath, hash] of Object.entries(hashes)) {
			if (typeof hash === 'string') {
				workspaceHashes.set(relativePath, hash);
			}
		}
		lastAcknowledgedHashes.set(workspaceKey, workspaceHashes);
	}

	async function persistAcknowledgedHashes(
		workspaceKey: string,
		hashes: Map<string, string>
	): Promise<void> {
		const stored = context.globalState.get<StoredAcknowledgedHashes>(
			acknowledgedHashesStorageKey,
			{}
		);
		const updated: StoredAcknowledgedHashes = {
			...stored,
			[workspaceKey]: Object.fromEntries(hashes),
		};
		await context.globalState.update(acknowledgedHashesStorageKey, updated);
		lastAcknowledgedHashes.set(workspaceKey, new Map(hashes));
	}

	async function persistAcknowledgedChanges(
		workspaceKey: string,
		changes: SourceChange[]
	): Promise<void> {
		const updatedHashes = new Map(
			lastAcknowledgedHashes.get(workspaceKey) ?? []
		);
		for (const change of changes) {
			if (change.status === 'deleted') {
				updatedHashes.delete(change.relativePath);
			} else if (change.currentHash !== undefined) {
				updatedHashes.set(change.relativePath, change.currentHash);
			}
		}
		await persistAcknowledgedHashes(workspaceKey, updatedHashes);
	}

	async function acknowledgeExecution(
		workspaceKey: string,
		executionId: string
	): Promise<boolean> {
		const record = executionHistory.find(
			(execution) =>
				execution.id === executionId &&
				execution.workspacePath !== 'Unknown' &&
				vscode.Uri.file(execution.workspacePath).toString() === workspaceKey
		);
		if (!record) return false;
		await persistAcknowledgedChanges(workspaceKey, record.sourceChanges);
		return true;
	}

	const activeBuilds = new Map<string, BuildAttempt>();
	const completedBuilds: BuildAttempt[] = [];
	const outputBuffers = new Map<string, OutputBuffers>();
	const diagnosticSnapshots = new Map<string, Set<string>>();
	const sessionWorkspaces = new Map<string, vscode.WorkspaceFolder | undefined>();

	const startListener = vscode.debug.onDidStartDebugSession((session) => {
		// Ignore internal Code Visualizer trace sessions so they never send duplicate snapshots
		if (isInternalTraceSession(session)) {
			return;
		}

		const startTimestamp = Date.now();
		const workspaceFolder = resolveWorkspaceFolder(session);
		const entryFile = resolveEntryFileForDebugSession(session, workspaceFolder);
		const language = detectLanguageFromDebugType(session.type, entryFile);

		// Only record top-level debug sessions for visualization replay (skip child adapters)
		if (!session.parentSession) {
			if (language === 'Python' && isPythonFilePath(entryFile)) {
				sessionVisualizerTargets.set(session.id, {
					kind: 'python',
					filePath: entryFile,
					displayName: basename(entryFile),
					language: 'Python',
				});
			} else if (session.configuration?.request === 'launch') {
				const displayName = entryFile ? basename(entryFile) : session.name;
				sessionVisualizerTargets.set(session.id, {
					kind: 'dap',
					displayName,
					language,
					target: {
						workspaceFolder,
						configuration: { ...session.configuration },
						language,
						displayName,
						entryFilePath: entryFile,
					},
				});
			}
		}

		output.appendLine(
			`Debug session started: ${session.name} (${session.type})`
		);

		const record: ExecutionRecord = {
			id: session.id,
			name: session.name,
			type: session.type,
			workspace: workspaceFolder?.name ?? 'Unknown',
			workspacePath: workspaceFolder?.uri.fsPath ?? 'Unknown',
			workingDirectory:
				typeof session.configuration.cwd === 'string'
					? session.configuration.cwd
					: undefined,
			sourceFiles: [],
			sourceChanges: [],
			startTime: new Date(startTimestamp).toISOString(),
			status: 'running',
			programOutput: [],
			diagnosticOutput: [],
			programOutputTruncated: false,
			diagnosticOutputTruncated: false,
		};

		sessionWorkspaces.set(session.id, workspaceFolder);

		const existingDiagnostics = new Set<string>();
		for (const [uri, diagnostics] of vscode.languages.getDiagnostics()) {
			if (!vscode.workspace.getWorkspaceFolder(uri)) continue;
			for (const diagnostic of diagnostics) {
				existingDiagnostics.add(getDiagnosticKey(uri, diagnostic));
			}
		}

		diagnosticSnapshots.set(session.id, existingDiagnostics);
		activeSessions.set(session.id, record);
		outputBuffers.set(session.id, { stdout: '', stderr: '', diagnostic: '' });

		const sourceSnapshotPromise = (async () => {
			try {
				if (!workspaceFolder || isLiveShareActive) return;

				const sourceFiles = await collectSourceFiles(workspaceFolder);
				if (!activeSessions.has(session.id)) return;

				record.sourceFiles = sourceFiles;

				const workspaceKey = workspaceFolder.uri.toString();
				const acknowledgedHashes = lastAcknowledgedHashes.get(workspaceKey);
				const sourceChanges: SourceChange[] = [];
				const currentPaths = new Set(sourceFiles.map((f) => f.relativePath));

				for (const file of sourceFiles) {
					const previousHash = acknowledgedHashes?.get(file.relativePath);
					const status: SourceChange['status'] =
						previousHash === undefined
							? 'added'
							: previousHash !== file.hash
								? 'modified'
								: 'unchanged';

					sourceChanges.push({
						path: file.path,
						relativePath: file.relativePath,
						status,
						previousHash,
						currentHash: file.hash,
					});
				}

				if (acknowledgedHashes) {
					for (const [relativePath, previousHash] of acknowledgedHashes) {
						if (currentPaths.has(relativePath)) continue;
						const absolutePath = join(workspaceFolder.uri.fsPath, relativePath);
						if (!existsSync(absolutePath)) {
							sourceChanges.push({
								path: absolutePath,
								relativePath,
								status: 'deleted',
								previousHash,
							});
						}
					}
				}

				record.sourceChanges = sourceChanges;
			} catch (error) {
				console.error('Could not collect source snapshot:', error);
			}
		})();

		sourceSnapshotPromises.set(session.id, sourceSnapshotPromise);
	});

	const endListener = vscode.debug.onDidTerminateDebugSession(
		async (session) => {
			if (isInternalTraceSession(session)) {
				return;
			}

			const sourceSnapshotPromise = sourceSnapshotPromises.get(session.id);
			if (sourceSnapshotPromise) {
				await sourceSnapshotPromise;
			}

			const record = activeSessions.get(session.id);
			const visualizerTarget = sessionVisualizerTargets.get(session.id);
			sessionVisualizerTargets.delete(session.id);

			if (!record) return;

			const endTimestamp = Date.now();
			record.endTime = new Date(endTimestamp).toISOString();
			record.duration = endTimestamp - Date.parse(record.startTime);
			record.status = 'unknown';

			const buffers = outputBuffers.get(session.id);
			if (buffers) {
				if (buffers.stdout.length > 0) {
					captureOutput(record, buffers, 'stdout', 'stdout', '\n');
				}
				if (buffers.stderr.length > 0) {
					captureOutput(record, buffers, 'stderr', 'stderr', '\n');
				}
				if (buffers.diagnostic.length > 0) {
					captureOutput(record, buffers, 'diagnostic', 'console', '\n');
				}
			}

			activeSessions.delete(session.id);
			outputBuffers.delete(session.id);
			diagnosticSnapshots.delete(session.id);
			sessionWorkspaces.delete(session.id);
			sourceSnapshotPromises.delete(session.id);

			executionHistory.push(record);

			const buildExitCode = lastBuildExitCode;
			lastBuildExitCode = undefined;

			if (!isLiveShareActive) {
				bridge.sendExecutionSnapshot({
					...record,
					exitCode: buildExitCode,
				});
				output.appendLine(
					`Snapshot queued for "${record.name}". Waiting for app save confirmation.`
				);
			} else {
				output.appendLine(
					`Snapshot skipped for "${record.name}" because Live Share is active.`
				);
			}

			if (visualizerTarget) {
				handleRunCompletedForVisualizer(visualizerTarget);
			}
		}
	);

	const diagnosticListener = vscode.languages.onDidChangeDiagnostics(
		(event) => {
			for (const uri of event.uris) {
				const diagnosticWorkspace = vscode.workspace.getWorkspaceFolder(uri);
				if (!diagnosticWorkspace) continue;

				const diagnostics = vscode.languages.getDiagnostics(uri);
				for (const build of activeBuilds.values()) {
					for (const diagnostic of diagnostics) {
						if (
							diagnostic.severity !== vscode.DiagnosticSeverity.Error &&
							diagnostic.severity !== vscode.DiagnosticSeverity.Warning
						) {
							continue;
						}
						const key = getDiagnosticKey(uri, diagnostic);
						if (build.knownDiagnostics.has(key)) continue;
						build.knownDiagnostics.add(key);

						const severity =
							diagnostic.severity === vscode.DiagnosticSeverity.Error
								? 'Error'
								: 'Warning';
						const file = vscode.workspace.asRelativePath(uri);
						const line = diagnostic.range.start.line + 1;
						const column = diagnostic.range.start.character + 1;
						const message = `${severity}: ${file}:${line}:${column}: ${diagnostic.message}`;

						if (build.diagnostics.length < 15) {
							build.diagnostics.push({
								source: diagnostic.source ?? 'Build',
								text: message,
							});
						} else {
							build.diagnosticsTruncated = true;
						}
					}
				}

				for (const record of activeSessions.values()) {
					const knownDiagnostics = diagnosticSnapshots.get(record.id);
					if (!knownDiagnostics) continue;

					const sessionWorkspace = sessionWorkspaces.get(record.id);
					if (
						sessionWorkspace &&
						sessionWorkspace.uri.toString() !== diagnosticWorkspace.uri.toString()
					) {
						continue;
					}

					for (const diagnostic of diagnostics) {
						if (
							diagnostic.severity !== vscode.DiagnosticSeverity.Error &&
							diagnostic.severity !== vscode.DiagnosticSeverity.Warning
						) {
							continue;
						}
						const key = getDiagnosticKey(uri, diagnostic);
						if (knownDiagnostics.has(key)) continue;
						knownDiagnostics.add(key);

						const severity =
							diagnostic.severity === vscode.DiagnosticSeverity.Error
								? 'Error'
								: 'Warning';
						const file = vscode.workspace.asRelativePath(uri);
						const line = diagnostic.range.start.line + 1;
						const column = diagnostic.range.start.character + 1;
						const source = diagnostic.source ?? 'VS Code';
						const message = `${severity}: ${file}:${line}:${column}: ${diagnostic.message}`;

						captureDiagnostic(record, source, message);
					}
				}
			}
		}
	);

	const taskStartListener = vscode.tasks.onDidStartTask((event) => {
		const task = event.execution.task;
		const build: BuildAttempt = {
			name: task.name,
			source: task.source,
			startTime: new Date().toISOString(),
			status: 'running',
			diagnostics: [],
			diagnosticsTruncated: false,
			knownDiagnostics: new Set<string>(),
		};

		for (const [uri, diagnostics] of vscode.languages.getDiagnostics()) {
			for (const diagnostic of diagnostics) {
				build.knownDiagnostics.add(getDiagnosticKey(uri, diagnostic));
			}
		}

		activeBuilds.set(`${task.definition.type}:${task.name}`, build);
	});

	const taskEndListener = vscode.tasks.onDidEndTaskProcess((event) => {
		const task = event.execution.task;
		const key = `${task.definition.type}:${task.name}`;
		const build = activeBuilds.get(key);
		if (!build) {
			return;
		}

		const endTimestamp = Date.now();
		build.endTime = new Date(endTimestamp).toISOString();
		build.duration = endTimestamp - Date.parse(build.startTime);
		build.exitCode = event.exitCode;
		lastBuildExitCode = event.exitCode;

		build.status =
			event.exitCode === 0
				? 'succeeded'
				: event.exitCode !== undefined
					? 'failed'
					: 'unknown';

		activeBuilds.delete(key);
		completedBuilds.push(build);
	});

	const trackerFactory = vscode.debug.registerDebugAdapterTrackerFactory('*', {
		createDebugAdapterTracker(session) {
			if (isInternalTraceSession(session)) {
				return undefined;
			}
			return {
				onDidSendMessage: (message) => {
					const msg = message as {
						type?: string;
						event?: string;
						body?: {
							category?: string;
							output?: string;
							reason?: string;
							threadId?: number;
						};
					};

					if (
						msg.type === 'event' &&
						msg.event === 'stopped' &&
						msg.body?.reason === 'exception' &&
						typeof msg.body.threadId === 'number'
					) {
						const record = activeSessions.get(session.id);
						if (record) {
							void (async () => {
								try {
									const result = await session.customRequest('exceptionInfo', {
										threadId: msg.body!.threadId,
									});
									if (!activeSessions.has(session.id)) return;

									const details = result.details;
									const exceptionType =
										details?.fullTypeName ??
										details?.typeName ??
										result.exceptionId ??
										'Unknown exception';
									const exceptionMessage =
										details?.message ??
										result.description ??
										'No exception message available';

									captureDiagnostic(
										record,
										'Runtime exception',
										`${exceptionType}: ${exceptionMessage}`
									);
									if (details?.stackTrace) {
										captureDiagnostic(
											record,
											'Exception stack trace',
											details.stackTrace
										);
									}
								} catch (error: unknown) {
									console.warn('Could not retrieve exception info:', error);
								}
							})();
						}
						return;
					}

					if (msg.type !== 'event' || msg.event !== 'output') return;

					const record = activeSessions.get(session.id);
					const buffers = outputBuffers.get(session.id);
					if (!record || !buffers || typeof msg.body?.output !== 'string') {
						return;
					}

					const category = msg.body.category ?? 'console';
					if (category === 'telemetry') return;

					if (category === 'stdout' || category === 'stderr') {
						captureOutput(record, buffers, category, category, msg.body.output);
					} else {
						captureOutput(
							record,
							buffers,
							'diagnostic',
							category,
							msg.body.output
						);
					}
				},
			};
		},
	});

	const historyCommand = vscode.commands.registerCommand(
		'codetracker.showHistory',
		async () => {
			if (executionHistory.length === 0) {
				vscode.window.showInformationMessage('No executions recorded yet.');
				return;
			}
			const selected = await vscode.window.showQuickPick(
				executionHistory.map((record) => ({
					label: record.name,
					description: `${record.status} | ${record.duration} ms`,
					detail: `${record.workspace} | ${record.startTime}`,
					record,
				})),
				{ placeHolder: 'Select an execution to inspect' }
			);
			if (!selected) return;
			const record = selected.record;
			vscode.window.showInformationMessage(
				`Execution: ${record.name}\nStatus: ${record.status}\nDuration: ${record.duration} ms`
			);
		}
	);

	context.subscriptions.push(
		bridge,
		shareWithMentorCommand,
		startListener,
		endListener,
		diagnosticListener,
		taskStartListener,
		taskEndListener,
		trackerFactory,
		historyCommand
	);
}

export function deactivate() {}