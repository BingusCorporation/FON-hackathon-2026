import * as vscode from 'vscode';
import { randomUUID } from 'crypto';
import { existsSync, readFileSync } from 'fs';
import { basename, resolve } from 'path';
import {
	HeapObject,
	TraceFrame,
	TraceResult,
	TraceStep,
	TraceValue,
} from './traceTypes';

export interface DapRunTarget {
	workspaceFolder?: vscode.WorkspaceFolder;
	configuration: vscode.DebugConfiguration;
	language: string;
	displayName: string;
	entryFilePath?: string;
}

interface DapStackFrame {
	id: number;
	name: string;
	line: number;
	source?: {
		name?: string;
		path?: string;
	};
}

interface DapScope {
	name: string;
	variablesReference: number;
	expensive?: boolean;
}

interface DapVariable {
	name: string;
	value: string;
	type?: string;
	variablesReference: number;
	memoryReference?: string;
	indexedVariables?: number;
	namedVariables?: number;
}

interface ActiveTrace {
	id: string;
	target: DapRunTarget;
	workspaceRootNorm?: string;
	sessions: Set<vscode.DebugSession>;
	steps: TraceStep[];
	files: Record<string, string>;
	stdout: string;
	truncated: boolean;
	error?: string;
	hasEnteredWorkspace: boolean;
	consecutiveExternalStops: number;
	stopping: boolean;
	processing: Promise<void>;
	idleTimer?: NodeJS.Timeout;
	totalTimer?: NodeJS.Timeout;
	settleTimer?: NodeJS.Timeout;
	resolvePromise: (result: TraceResult) => void;
	finished: boolean;
}

const MAX_DAP_STEPS = 220;
const MAX_VAR_DEPTH = 3;
const MAX_VAR_CHILDREN = 25;
const TOTAL_TIMEOUT_MS = 25_000;
const IDLE_TIMEOUT_MS = 6_000;

const SKIPPED_VARIABLE_NAMES = new Set([
	'__proto__',
	'[[Prototype]]',
	'[[FunctionLocation]]',
	'[[Scopes]]',
	'Static members',
	'Non-Public members',
	'Raw View',
	'[Raw View]',
	'Results View',
]);

const DAP_NOISE_PATTERNS: RegExp[] = [
	/^=thread-group-/i,
	/^=library-/i,
	/^Loaded '.*'\./i,
	/^The program '.*' has exited/i,
	/^\[Thread debugging/i,
	/^Using host libthread_db/i,
	/^\[Inferior \d+/i,
	/^GNU gdb\b/i,
	/^Warning: Debuggee/i,
];

export function getInternalTraceId(
	session: vscode.DebugSession | undefined
): string | undefined {
	let cur: vscode.DebugSession | undefined = session;
	while (cur) {
		const id = cur.configuration?.__codementorTraceId;
		if (typeof id === 'string' && id.length > 0) {
			return id;
		}
		cur = cur.parentSession;
	}
	return undefined;
}

export function isInternalTraceSession(session: vscode.DebugSession): boolean {
	return getInternalTraceId(session) !== undefined;
}

export function detectLanguageFromDebugType(
	debugType: string,
	entryFilePath?: string
): string {
	const t = debugType.toLowerCase();
	if (t.includes('python') || t.includes('debugpy')) return 'Python';
	if (t.includes('cpp') || t.includes('lldb') || t.includes('gdb')) {
		return entryFilePath?.toLowerCase().endsWith('.c') ? 'C' : 'C++';
	}
	if (t.includes('coreclr') || t === 'clr') return 'C#';
	if (t.includes('java')) return 'Java';
	if (t.includes('node') || t.includes('chrome') || t.includes('msedge')) {
		return entryFilePath?.toLowerCase().endsWith('.ts')
			? 'TypeScript'
			: 'JavaScript';
	}
	if (t.includes('go') || t.includes('delve')) return 'Go';
	if (t.includes('dart')) return 'Dart';

	const lowerPath = entryFilePath?.toLowerCase() ?? '';
	if (lowerPath.endsWith('.cpp') || lowerPath.endsWith('.cc')) return 'C++';
	if (lowerPath.endsWith('.c')) return 'C';
	if (lowerPath.endsWith('.cs')) return 'C#';
	if (lowerPath.endsWith('.java')) return 'Java';
	if (lowerPath.endsWith('.ts')) return 'TypeScript';
	if (lowerPath.endsWith('.js')) return 'JavaScript';
	return debugType || 'Code';
}

function normalizePath(p: string): string {
	const resolved = resolve(p);
	return process.platform === 'win32' ? resolved.toLowerCase() : resolved;
}

function isFileInWorkspace(
	filePath: string | undefined,
	workspaceRootNorm: string | undefined
): boolean {
	if (!filePath || !existsSync(filePath)) return false;
	const norm = normalizePath(filePath);
	if (
		norm.includes(`${process.platform === 'win32' ? '\\' : '/'}node_modules${process.platform === 'win32' ? '\\' : '/'}`)
	) {
		return false;
	}
	if (!workspaceRootNorm) return true;
	const sep = process.platform === 'win32' ? '\\' : '/';
	return (
		norm === workspaceRootNorm ||
		norm.startsWith(
			workspaceRootNorm.endsWith(sep)
				? workspaceRootNorm
				: `${workspaceRootNorm}${sep}`
		)
	);
}

function parsePrimitiveValue(rawValue: string, type?: string): TraceValue {
	const val = rawValue.trim();
	if (val.length === 0) return { special: '(empty)' };

	if (
		val === 'null' ||
		val === 'nullptr' ||
		val === 'None' ||
		val === 'nil' ||
		val === '0x0' ||
		val === '0x0000000000000000'
	) {
		return null;
	}
	if (val === 'undefined') return { special: 'undefined' };
	if (val === 'true' || val === 'True') return true;
	if (val === 'false' || val === 'False') return false;

	// Strip C++ char/int suffix like "65 'A'" or quoted strings
	if (
		(val.startsWith('"') && val.endsWith('"')) ||
		(val.startsWith("'") && val.endsWith("'"))
	) {
		try {
			if (val.startsWith('"')) {
				return JSON.parse(val) as string;
			}
		} catch {
			// Fall through to raw string slicing
		}
		return val.slice(1, -1);
	}

	if (/^-?\d+(\.\d+)?$/.test(val)) {
		const num = Number(val);
		if (Number.isFinite(num)) return num;
	}

	// Clean up C++ string values like 0x5555... "hello"
	const cppQuotedMatch = val.match(/^0x[0-9a-fA-F]+\s+"(.*)"$/);
	if (cppQuotedMatch) {
		return cppQuotedMatch[1];
	}

	const label =
		type && !val.includes(type) && val.length < 40
			? `${val}`
			: val.length > 100
				? `${val.slice(0, 100)}...`
				: val;
	return { special: label };
}

function buildTraceConfiguration(
	base: vscode.DebugConfiguration,
	traceId: string
): vscode.DebugConfiguration {
	const copy: vscode.DebugConfiguration = {
		...base,
		__codementorTraceId: traceId,
	};

	const t = (copy.type ?? '').toLowerCase();
	if (t === 'cppdbg' || t === 'cppvsdbg') {
		copy.stopAtEntry = true;
		copy.externalConsole = false;
	} else if (t === 'coreclr' || t === 'clr') {
		copy.stopAtEntry = true;
		copy.console = 'internalConsole';
	} else if (t === 'java') {
		copy.stopOnEntry = true;
		copy.console = 'internalConsole';
	} else if (t.includes('node')) {
		copy.stopOnEntry = true;
		copy.console = 'internalConsole';
	} else {
		copy.stopOnEntry = true;
		copy.stopAtEntry = true;
	}

	return copy;
}

export class DapTraceManager implements vscode.Disposable {
	private readonly activeTraces = new Map<string, ActiveTrace>();
	private readonly disposables: vscode.Disposable[] = [];

	constructor() {
		this.disposables.push(
			vscode.debug.onDidStartDebugSession((session) => {
				const traceId = getInternalTraceId(session);
				if (!traceId) return;
				const trace = this.activeTraces.get(traceId);
				if (!trace) return;
				trace.sessions.add(session);
				if (trace.settleTimer) {
					clearTimeout(trace.settleTimer);
					trace.settleTimer = undefined;
				}
			}),
			vscode.debug.onDidTerminateDebugSession((session) => {
				const traceId = getInternalTraceId(session);
				if (!traceId) return;
				const trace = this.activeTraces.get(traceId);
				if (!trace) return;
				trace.sessions.delete(session);

				if (trace.sessions.size === 0 && !trace.finished) {
					// Short grace window in case a parent session finishes right as a child starts
					trace.settleTimer = setTimeout(() => {
						if (trace.sessions.size === 0) {
							void trace.processing.finally(() => this.finishTrace(trace));
						}
					}, 250);
				}
			}),
			vscode.debug.registerDebugAdapterTrackerFactory('*', {
				createDebugAdapterTracker: (session) => {
					const traceId = getInternalTraceId(session);
					if (!traceId) return undefined;

					return {
						onDidSendMessage: (message: unknown) => {
							const trace = this.activeTraces.get(traceId);
							if (!trace || trace.finished) return;
							this.handleDapEvent(trace, session, message);
						},
					};
				},
			})
		);
	}

	public async trace(target: DapRunTarget): Promise<TraceResult> {
		const traceId = randomUUID();
		const workspaceRootNorm = target.workspaceFolder
			? normalizePath(target.workspaceFolder.uri.fsPath)
			: undefined;

		return new Promise<TraceResult>((resolvePromise) => {
			const trace: ActiveTrace = {
				id: traceId,
				target,
				workspaceRootNorm,
				sessions: new Set(),
				steps: [],
				files: {},
				stdout: '',
				truncated: false,
				hasEnteredWorkspace: false,
				consecutiveExternalStops: 0,
				stopping: false,
				processing: Promise.resolve(),
				resolvePromise,
				finished: false,
			};

			if (target.entryFilePath && existsSync(target.entryFilePath)) {
				try {
					trace.files[target.entryFilePath] = readFileSync(
						target.entryFilePath,
						'utf8'
					);
				} catch {
					// Ignore read errors
				}
			}

			trace.totalTimer = setTimeout(() => {
				trace.error =
					trace.error ??
					'Trace timed out (program may be waiting for console input or running a long loop).';
				void this.stopAllSessions(trace);
			}, TOTAL_TIMEOUT_MS);

			this.activeTraces.set(traceId, trace);

			const launchConfig = buildTraceConfiguration(
				target.configuration,
				traceId
			);

			void Promise.resolve(
				vscode.debug.startDebugging(target.workspaceFolder, launchConfig)
			).then(
				(started) => {
					if (!started) {
						trace.error = `Could not start ${target.language} debugger for visualization. Check your debug configuration.`;
						this.finishTrace(trace);
					}
				},
				(err: unknown) => {
					trace.error = `Failed to launch ${target.language} tracer: ${
						err instanceof Error ? err.message : String(err)
					}`;
					this.finishTrace(trace);
				}
			);
		});
	}

	private resetIdleTimer(trace: ActiveTrace): void {
		if (trace.idleTimer) clearTimeout(trace.idleTimer);
		trace.idleTimer = setTimeout(() => {
			if (trace.finished || trace.stopping) return;
			trace.error =
				trace.error ??
				'Execution paused waiting for input or a long operation. Showing steps captured so far.';
			void this.stopAllSessions(trace);
		}, IDLE_TIMEOUT_MS);
	}

	private handleDapEvent(
		trace: ActiveTrace,
		session: vscode.DebugSession,
		rawMessage: unknown
	): void {
		const msg = rawMessage as {
			type?: string;
			event?: string;
			body?: {
				category?: string;
				output?: string;
				reason?: string;
				threadId?: number;
			};
		};

		if (msg.type !== 'event') return;

		if (msg.event === 'output' && typeof msg.body?.output === 'string') {
			const category = msg.body.category ?? 'console';
			if (category === 'stdout' || category === 'stderr') {
				const text = msg.body.output;
				const lines = text.split(/\r?\n/);
				const filtered = lines.filter(
					(l) => !DAP_NOISE_PATTERNS.some((p) => p.test(l.trim()))
				);
				const cleaned = filtered.join('\n');
				if (cleaned.length > 0 && trace.stdout.length < 32_000) {
					trace.stdout += cleaned;
				}
			}
			return;
		}

		if (msg.event === 'stopped') {
			this.resetIdleTimer(trace);
			const reason = msg.body?.reason ?? 'step';
			const threadId = msg.body?.threadId;
			trace.processing = trace.processing.then(() =>
				this.onStopped(trace, session, reason, threadId)
			);
		}
	}

	private async onStopped(
		trace: ActiveTrace,
		session: vscode.DebugSession,
		reason: string,
		threadIdArg: number | undefined
	): Promise<void> {
		if (trace.finished || trace.stopping) return;

		try {
			let threadId = threadIdArg;
			if (typeof threadId !== 'number') {
				const threadsRes = (await session.customRequest('threads')) as {
					threads?: { id: number }[];
				};
				threadId = threadsRes.threads?.[0]?.id;
			}
			if (typeof threadId !== 'number') {
				await this.stopAllSessions(trace);
				return;
			}

			const stackRes = (await session.customRequest('stackTrace', {
				threadId,
				startFrame: 0,
				levels: 20,
			})) as { stackFrames?: DapStackFrame[] };

			const allFrames = stackRes.stackFrames ?? [];
			if (allFrames.length === 0) {
				await session.customRequest('continue', { threadId });
				return;
			}

			const topFrame = allFrames[0];
			const topPath = topFrame.source?.path;
			const topInWorkspace = isFileInWorkspace(topPath, trace.workspaceRootNorm);
			const workspaceFrames = allFrames.filter((f) =>
				isFileInWorkspace(f.source?.path, trace.workspaceRootNorm)
			);

			if (!topInWorkspace) {
				trace.consecutiveExternalStops += 1;

				// Program returned out of user's main() into runtime teardown
				if (trace.hasEnteredWorkspace && workspaceFrames.length === 0) {
					await session.customRequest('continue', { threadId });
					return;
				}

				if (trace.consecutiveExternalStops > 18) {
					await session.customRequest('continue', { threadId });
					return;
				}

				if (workspaceFrames.length > 0) {
					try {
						await session.customRequest('stepOut', { threadId });
					} catch {
						await session.customRequest('next', { threadId });
					}
				} else {
					await session.customRequest('stepIn', { threadId });
				}
				return;
			}

			trace.hasEnteredWorkspace = true;
			trace.consecutiveExternalStops = 0;

			// Cache source code for every workspace file encountered
			for (const fr of workspaceFrames) {
				const p = fr.source?.path;
				if (p && !trace.files[p] && existsSync(p)) {
					try {
						trace.files[p] = readFileSync(p, 'utf8');
					} catch {
						// Ignore unreadable files
					}
				}
			}

			const heap: Record<string, HeapObject> = {};
			const globals: Record<string, TraceValue> = {};
			const stack: TraceFrame[] = [];

			// Capture frames bottom-to-top (Python Tutor order)
			const orderedFrames = [...workspaceFrames].reverse();
			for (const fr of orderedFrames) {
				const locals: Record<string, TraceValue> = {};
				try {
					const scopesRes = (await session.customRequest('scopes', {
						frameId: fr.id,
					})) as { scopes?: DapScope[] };

					for (const scope of scopesRes.scopes ?? []) {
						if (scope.variablesReference <= 0) continue;
						const lowerScope = scope.name.toLowerCase();
						if (
							lowerScope.includes('register') ||
							(scope.expensive && !lowerScope.includes('local'))
						) {
							continue;
						}

						const isGlobalScope =
							lowerScope === 'global' ||
							lowerScope === 'globals' ||
							lowerScope === 'static';
						// Skip massive Node/browser global scopes
						if (
							isGlobalScope &&
							(trace.target.language === 'JavaScript' ||
								trace.target.language === 'TypeScript')
						) {
							continue;
						}

						const targetMap = isGlobalScope ? globals : locals;
						const vars = await this.fetchVariables(
							session,
							scope.variablesReference
						);
						for (const v of vars) {
							if (SKIPPED_VARIABLE_NAMES.has(v.name)) continue;
							targetMap[v.name] = await this.encodeVariable(
								session,
								v,
								heap,
								0
							);
						}
					}
				} catch {
					// Ignore scope inspection errors for individual frames
				}

				stack.push({
					funcName: fr.name || 'frame',
					line: fr.line || 1,
					fileName: fr.source?.name ?? (fr.source?.path ? basename(fr.source.path) : undefined),
					locals,
				});
			}

			let exceptionMsg: string | undefined;
			if (reason === 'exception') {
				try {
					const exc = (await session.customRequest('exceptionInfo', {
						threadId,
					})) as {
						exceptionId?: string;
						description?: string;
						details?: { typeName?: string; message?: string };
					};
					const excType =
						exc.details?.typeName ?? exc.exceptionId ?? 'Exception';
					const excBody = exc.details?.message ?? exc.description ?? '';
					exceptionMsg = excBody ? `${excType}: ${excBody}` : excType;
				} catch {
					exceptionMsg = 'Runtime exception occurred';
				}
			}

			const stepFilePath = topPath ?? trace.target.entryFilePath ?? '';
			trace.steps.push({
				step: trace.steps.length + 1,
				line: topFrame.line || 1,
				filePath: stepFilePath,
				fileName: topFrame.source?.name ?? (stepFilePath ? basename(stepFilePath) : trace.target.displayName),
				event: reason === 'exception' ? 'exception' : 'step_line',
				funcName: topFrame.name || 'main',
				globals,
				stack,
				heap,
				stdout: trace.stdout,
				exceptionMsg,
			});

			if (reason === 'exception') {
				await this.stopAllSessions(trace);
				return;
			}

			if (trace.steps.length >= MAX_DAP_STEPS) {
				trace.truncated = true;
				await this.stopAllSessions(trace);
				return;
			}

			try {
				await session.customRequest('stepIn', { threadId });
			} catch {
				await session.customRequest('next', { threadId });
			}
		} catch {
			// Session likely terminated mid-request
		}
	}

	private async fetchVariables(
		session: vscode.DebugSession,
		variablesReference: number
	): Promise<DapVariable[]> {
		try {
			const res = (await session.customRequest('variables', {
				variablesReference,
				count: MAX_VAR_CHILDREN,
			})) as { variables?: DapVariable[] };
			return (res.variables ?? []).slice(0, MAX_VAR_CHILDREN);
		} catch {
			return [];
		}
	}

	private async encodeVariable(
		session: vscode.DebugSession,
		variable: DapVariable,
		heap: Record<string, HeapObject>,
		depth: number
	): Promise<TraceValue> {
		if (variable.variablesReference <= 0 || depth >= MAX_VAR_DEPTH) {
			return parsePrimitiveValue(variable.value, variable.type);
		}

		// Use memoryReference when non-null so aliased pointers/references share the same heap box
		const hasMemRef =
			typeof variable.memoryReference === 'string' &&
			variable.memoryReference.length > 0 &&
			!/^0x0+$/i.test(variable.memoryReference);
		const objId = hasMemRef
			? `mem:${variable.memoryReference}`
			: `ref:${variable.variablesReference}`;

		if (heap[objId]) {
			return { ref: objId };
		}

		const children = await this.fetchVariables(
			session,
			variable.variablesReference
		);
		const filtered = children.filter(
			(c) => !SKIPPED_VARIABLE_NAMES.has(c.name)
		);

		if (filtered.length === 0) {
			return parsePrimitiveValue(variable.value, variable.type);
		}

		const typeText = (variable.type ?? '').trim();
		const looksIndexed =
			(variable.indexedVariables ?? 0) > 0 ||
			/(\[\]|vector|array|list)/i.test(typeText) ||
			filtered.every((c) => /^\[?\d+\]?$/.test(c.name));

		if (looksIndexed) {
			const heapObj: HeapObject = {
				id: objId,
				type: 'list',
				name: typeText || undefined,
				items: [],
			};
			heap[objId] = heapObj;
			for (const child of filtered) {
				if (child.name === 'length' || child.name === 'Length' || child.name === 'Count') {
					continue;
				}
				heapObj.items!.push(
					await this.encodeVariable(session, child, heap, depth + 1)
				);
			}
			return { ref: objId };
		}

		const heapObj: HeapObject = {
			id: objId,
			type: 'instance',
			name: typeText || variable.name,
			attrs: [],
		};
		heap[objId] = heapObj;

		for (const child of filtered) {
			heapObj.attrs!.push([
				child.name,
				await this.encodeVariable(session, child, heap, depth + 1),
			]);
		}
		return { ref: objId };
	}

	private async stopAllSessions(trace: ActiveTrace): Promise<void> {
		if (trace.stopping) return;
		trace.stopping = true;
		for (const s of Array.from(trace.sessions)) {
			try {
				await vscode.debug.stopDebugging(s);
			} catch {
				// Ignore stop errors
			}
		}
		setTimeout(() => {
			if (!trace.finished) {
				this.finishTrace(trace);
			}
		}, 1200);
	}

	private finishTrace(trace: ActiveTrace): void {
		if (trace.finished) return;
		trace.finished = true;
		if (trace.idleTimer) clearTimeout(trace.idleTimer);
		if (trace.totalTimer) clearTimeout(trace.totalTimer);
		if (trace.settleTimer) clearTimeout(trace.settleTimer);
		this.activeTraces.delete(trace.id);

		const primaryPath =
			trace.steps[0]?.filePath || trace.target.entryFilePath || '';
		const primaryCode = primaryPath ? trace.files[primaryPath] ?? '' : '';

		trace.resolvePromise({
			language: trace.target.language,
			supportsStdin: false,
			filePath: primaryPath,
			fileName:
				trace.steps[0]?.fileName ||
				(primaryPath ? basename(primaryPath) : trace.target.displayName),
			code: primaryCode,
			files: trace.files,
			steps: trace.steps,
			truncated: trace.truncated,
			error:
				trace.error ??
				(trace.steps.length === 0
					? `No workspace lines were stepped during the ${trace.target.language} trace. Make sure debug symbols are enabled (e.g. -g for C++).`
					: undefined),
		});
	}

	public dispose(): void {
		for (const trace of this.activeTraces.values()) {
			void this.stopAllSessions(trace);
		}
		for (const d of this.disposables) {
			d.dispose();
		}
	}
}