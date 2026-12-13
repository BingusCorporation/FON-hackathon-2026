import * as vscode from 'vscode';
import { randomBytes } from 'crypto';
import { TraceResult } from './traceTypes';
import { tracePythonFile } from './pythonTracer';
import { DapRunTarget, DapTraceManager } from './dapTracer';
import { BugHuntManager } from './bugHuntManager';

export type VisualizerTarget =
	| { kind: 'python'; filePath: string; displayName: string; language: 'Python' }
	| { kind: 'dap'; target: DapRunTarget; displayName: string; language: string };

export class CodeVisualizerPanel implements vscode.Disposable {
	private panel?: vscode.WebviewPanel;
	private currentTarget?: VisualizerTarget;
	private currentStdin = '';
	private readonly bugHuntSub: vscode.Disposable;

	constructor(
		private readonly dapTracer: DapTraceManager,
		private readonly bugHuntManager: BugHuntManager
	) {
		this.bugHuntSub = this.bugHuntManager.onDidChange((state) => {
			if (this.panel) {
				void this.panel.webview.postMessage({
					type: 'bugHuntState',
					state,
				});
			}
		});
	}

	public isOpen(): boolean {
		return this.panel !== undefined;
	}

	public async show(
		target: VisualizerTarget,
		customStdin?: string
	): Promise<void> {
		this.currentTarget = target;
		if (customStdin !== undefined) {
			this.currentStdin = customStdin;
		}

		if (!this.panel) {
			this.panel = vscode.window.createWebviewPanel(
				'codetracker.codeVisualizer',
				'Code Visualizer',
				vscode.ViewColumn.Beside,
				{
					enableScripts: true,
					retainContextWhenHidden: true,
				}
			);

			this.panel.webview.html = this.getHtml(this.panel.webview);

			this.panel.onDidDispose(() => {
				this.panel = undefined;
			});

			this.panel.webview.onDidReceiveMessage(
				(msg: {
					type?: string;
					stdin?: string;
					fileName?: string;
					line?: number;
				}) => {
					if (msg.type === 'ready' && this.panel) {
						void this.panel.webview.postMessage({
							type: 'bugHuntState',
							state: this.bugHuntManager.getState(),
						});
						return;
					}
					if (msg.type === 'rerun' && this.currentTarget) {
						this.currentStdin = msg.stdin ?? '';
						void this.runAndPost(this.currentTarget, this.currentStdin);
						return;
					}
					if (
						msg.type === 'reportCulpritLine' &&
						typeof msg.fileName === 'string' &&
						typeof msg.line === 'number'
					) {
						void this.bugHuntManager.submitGuess(msg.fileName, msg.line);
						return;
					}
					if (msg.type === 'unlockBugHuntHint') {
						void this.bugHuntManager.unlockHint();
					}
				}
			);
		} else {
			this.panel.reveal(vscode.ViewColumn.Beside, true);
		}

		await this.runAndPost(target, this.currentStdin);
	}

	public async refreshIfOpen(target: VisualizerTarget): Promise<void> {
		if (!this.panel) return;
		this.currentTarget = target;
		await this.runAndPost(target, this.currentStdin);
	}

	private async runAndPost(
		target: VisualizerTarget,
		stdinInput: string
	): Promise<void> {
		if (!this.panel) return;
		await this.panel.webview.postMessage({
			type: 'loading',
			language: target.language,
			displayName: target.displayName,
		});

		const result: TraceResult =
			target.kind === 'python'
				? await tracePythonFile(target.filePath, stdinInput)
				: await this.dapTracer.trace(target.target);

		if (!this.panel) return;
		this.panel.title = `Visualizer: ${result.fileName} (${result.language})`;
		await this.panel.webview.postMessage({
			type: 'traceResult',
			result,
			stdin: stdinInput,
		});
		await this.panel.webview.postMessage({
			type: 'bugHuntState',
			state: this.bugHuntManager.getState(),
		});
	}

	public dispose(): void {
		this.bugHuntSub.dispose();
		this.panel?.dispose();
		this.panel = undefined;
	}

	private getHtml(webview: vscode.Webview): string {
		const nonce = randomBytes(16).toString('hex');

		return /* html */ `
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8" />
<meta
	http-equiv="Content-Security-Policy"
	content="default-src 'none'; style-src ${webview.cspSource} 'unsafe-inline'; script-src 'nonce-${nonce}';"
/>
<meta name="viewport" content="width=device-width, initial-scale=1.0" />
<style>
	:root {
		--bg: var(--vscode-editor-background);
		--panel: var(--vscode-sideBar-background);
		--border: var(--vscode-panel-border);
		--fg: var(--vscode-editor-foreground);
		--muted: var(--vscode-descriptionForeground);
		--accent: var(--vscode-button-background);
		--accent-fg: var(--vscode-button-foreground);
		--accent-hover: var(--vscode-button-hoverBackground);
		--highlight: rgba(255, 207, 104, 0.18);
		--changed: rgba(255, 207, 104, 0.28);
		--arrow-cur: #e06c75;
		--arrow-prev: #98c379;
		--pointer: #61afef;
	}
	* { box-sizing: border-box; }
	body {
		margin: 0;
		padding: 0;
		background: var(--bg);
		color: var(--fg);
		font-family: var(--vscode-font-family);
		height: 100vh;
		display: flex;
		flex-direction: column;
		overflow: hidden;
	}
	header {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: 8px;
		padding: 10px 14px;
		background: var(--panel);
		border-bottom: 1px solid var(--border);
	}
	.title-wrap {
		display: flex;
		align-items: center;
		gap: 8px;
		margin-right: auto;
	}
	.title { font-weight: 700; font-size: 13px; }
	.lang-badge {
		font-size: 10px;
		font-weight: 700;
		text-transform: uppercase;
		letter-spacing: 0.6px;
		padding: 2px 7px;
		border-radius: 999px;
		background: rgba(97, 175, 239, 0.2);
		color: var(--pointer);
		border: 1px solid rgba(97, 175, 239, 0.45);
	}
	.controls {
		display: flex;
		align-items: center;
		gap: 6px;
		flex-wrap: wrap;
	}
	button {
		background: var(--vscode-button-secondaryBackground);
		color: var(--vscode-button-secondaryForeground);
		border: 1px solid var(--border);
		border-radius: 4px;
		padding: 4px 9px;
		cursor: pointer;
		font-size: 12px;
	}
	button:hover:not(:disabled) {
		background: var(--vscode-button-secondaryHoverBackground);
	}
	button.primary {
		background: var(--accent);
		color: var(--accent-fg);
		border-color: transparent;
	}
	button.primary:hover:not(:disabled) {
		background: var(--accent-hover);
	}
	button:disabled { opacity: 0.45; cursor: default; }
	#stepSlider { width: 150px; }
	#stepLabel { font-size: 12px; color: var(--muted); min-width: 90px; text-align: center; }

	.stdin-bar {
		display: none;
		padding: 8px 14px;
		background: var(--panel);
		border-bottom: 1px solid var(--border);
		gap: 8px;
		align-items: center;
	}
	.stdin-bar.open { display: flex; }
	.stdin-bar textarea {
		flex: 1;
		min-height: 44px;
		max-height: 90px;
		background: var(--vscode-input-background);
		color: var(--vscode-input-foreground);
		border: 1px solid var(--vscode-input-border, var(--border));
		border-radius: 4px;
		font-family: var(--vscode-editor-font-family, monospace);
		font-size: 12px;
		padding: 6px;
	}

	.banner {
		display: none;
		padding: 8px 14px;
		font-size: 12px;
		border-bottom: 1px solid var(--border);
	}
	.banner.error {
		display: block;
		background: rgba(224, 108, 117, 0.18);
		color: #ff9ba3;
	}
	.banner.warn {
		display: block;
		background: rgba(255, 207, 104, 0.16);
		color: #ffcf68;
	}

	.bughunt-bar {
		display: none;
		padding: 10px 14px;
		background: rgba(224, 108, 117, 0.12);
		border-bottom: 1px solid rgba(224, 108, 117, 0.35);
		gap: 10px;
		align-items: center;
		flex-wrap: wrap;
	}
	.bughunt-bar.active { display: flex; }
	.bughunt-bar.solved {
		background: rgba(152, 195, 121, 0.14);
		border-bottom-color: rgba(152, 195, 121, 0.45);
	}
	.bughunt-info { flex: 1; min-width: 240px; font-size: 12px; }
	.bughunt-title { font-weight: 700; margin-bottom: 2px; }
	.bughunt-feedback { margin-top: 4px; font-weight: 600; }
	.bughunt-feedback.correct { color: #98c379; }
	.bughunt-feedback.wrong { color: #ff9ba3; }
	.bughunt-hint { margin-top: 4px; color: #ffcf68; font-style: italic; }

	.workspace {
		flex: 1;
		display: grid;
		grid-template-columns: minmax(280px, 44%) 1fr;
		min-height: 0;
	}

	.left-pane {
		display: flex;
		flex-direction: column;
		border-right: 1px solid var(--border);
		min-height: 0;
	}
	.code-container {
		flex: 1;
		overflow: auto;
		padding: 10px 0;
		font-family: var(--vscode-editor-font-family, monospace);
		font-size: 13px;
		line-height: 1.55;
	}
	.code-line {
		display: grid;
		grid-template-columns: 28px 34px 1fr;
		padding: 0 10px 0 6px;
		white-space: pre;
	}
	.code-line.current { background: var(--highlight); }
	.code-line.clickable { cursor: pointer; }
	.code-line.clickable:hover { background: rgba(97, 175, 239, 0.12); }
	.code-line.suspect {
		outline: 1px dashed #e06c75;
		background: rgba(224, 108, 117, 0.18);
	}
	.code-line.culprit-solved {
		outline: 1px solid #98c379;
		background: rgba(152, 195, 121, 0.22);
	}
	.gutter-arrow { text-align: center; font-weight: 700; }
	.gutter-arrow.cur { color: var(--arrow-cur); }
	.gutter-arrow.prev { color: var(--arrow-prev); }
	.line-num { color: var(--muted); text-align: right; padding-right: 10px; user-select: none; }

	.output-box {
		height: 140px;
		border-top: 1px solid var(--border);
		background: var(--panel);
		display: flex;
		flex-direction: column;
	}
	.pane-header {
		font-size: 11px;
		text-transform: uppercase;
		letter-spacing: 0.6px;
		color: var(--muted);
		padding: 6px 12px;
		border-bottom: 1px solid var(--border);
		font-weight: 700;
		display: flex;
		justify-content: space-between;
	}
	#stdoutView {
		flex: 1;
		margin: 0;
		padding: 8px 12px;
		overflow: auto;
		font-family: var(--vscode-editor-font-family, monospace);
		font-size: 12px;
		white-space: pre-wrap;
	}

	.viz-pane {
		position: relative;
		overflow: auto;
		padding: 16px;
	}
	.viz-grid {
		position: relative;
		display: grid;
		grid-template-columns: minmax(190px, 1fr) minmax(220px, 1.3fr);
		gap: 36px;
		min-height: 100%;
		align-items: start;
	}
	.col-title {
		font-size: 11px;
		text-transform: uppercase;
		letter-spacing: 0.7px;
		color: var(--muted);
		margin-bottom: 10px;
		font-weight: 700;
	}
	.frame-card, .heap-card {
		background: var(--panel);
		border: 1px solid var(--border);
		border-radius: 6px;
		margin-bottom: 12px;
		overflow: hidden;
	}
	.frame-card.active {
		border-color: var(--pointer);
		box-shadow: 0 0 0 1px rgba(97, 175, 239, 0.35);
	}
	.card-title {
		font-size: 12px;
		font-weight: 700;
		padding: 6px 10px;
		border-bottom: 1px solid var(--border);
		background: rgba(128, 128, 128, 0.08);
	}
	.var-table {
		width: 100%;
		border-collapse: collapse;
		font-family: var(--vscode-editor-font-family, monospace);
		font-size: 12px;
	}
	.var-table td {
		padding: 5px 10px;
		border-bottom: 1px solid rgba(128, 128, 128, 0.14);
		vertical-align: middle;
	}
	.var-table tr:last-child td { border-bottom: none; }
	.var-table tr.changed { background: var(--changed); }
	.var-name { color: var(--muted); text-align: right; width: 42%; padding-right: 10px; }
	.val-prim { font-weight: 600; }
	.val-str { color: #98c379; }
	.val-num { color: #d19a66; }
	.val-bool { color: #c678dd; }
	.val-none { color: var(--muted); font-style: italic; }

	.ptr-dot {
		display: inline-flex;
		align-items: center;
		justify-content: center;
		width: 16px;
		height: 16px;
		border-radius: 50%;
		background: rgba(97, 175, 239, 0.22);
		border: 1.5px solid var(--pointer);
		color: var(--pointer);
		font-size: 9px;
		font-weight: 700;
	}

	.seq-row {
		display: flex;
		flex-wrap: wrap;
		gap: 4px;
		padding: 8px;
		font-family: var(--vscode-editor-font-family, monospace);
		font-size: 12px;
	}
	.seq-cell {
		border: 1px solid var(--border);
		border-radius: 4px;
		min-width: 34px;
		text-align: center;
		background: var(--bg);
	}
	.seq-idx {
		font-size: 10px;
		color: var(--muted);
		border-bottom: 1px solid var(--border);
		padding: 1px 4px;
	}
	.seq-val { padding: 4px 6px; }

	#arrowSvg {
		position: absolute;
		top: 0;
		left: 0;
		pointer-events: none;
		overflow: visible;
		z-index: 10;
	}
	.empty-note { color: var(--muted); font-size: 12px; padding: 8px 10px; }
</style>
</head>
<body>
	<header>
		<div class="title-wrap">
			<div class="title" id="fileTitle">Code Visualizer</div>
			<span class="lang-badge" id="langBadge" style="display:none"></span>
		</div>
		<div class="controls">
			<button id="firstBtn" title="First step (Home)">|&lt;</button>
			<button id="prevBtn" title="Previous step (Left Arrow)">&lt; Prev</button>
			<button id="playBtn" class="primary" title="Play / Pause (Space)">Play</button>
			<button id="nextBtn" title="Next step (Right Arrow)">Next &gt;</button>
			<button id="lastBtn" title="Last step (End)">&gt;|</button>
			<input id="stepSlider" type="range" min="0" max="0" value="0" />
			<span id="stepLabel">0 / 0</span>
			<button id="toggleStdinBtn" style="display:none">input()</button>
			<button id="rerunBtn">Re-run</button>
		</div>
	</header>

	<div class="stdin-bar" id="stdinBar">
		<textarea id="stdinInput" placeholder="Optional stdin lines for Python scripts using input()..."></textarea>
		<button id="applyStdinBtn" class="primary">Run with Input</button>
	</div>

	<div class="banner" id="banner"></div>

	<div class="bughunt-bar" id="bugHuntBar">
		<div class="bughunt-info">
			<div class="bughunt-title" id="bugHuntTitle"></div>
			<div id="bugHuntSymptom"></div>
			<div class="bughunt-hint" id="bugHuntHint" style="display:none"></div>
			<div class="bughunt-feedback" id="bugHuntFeedback" style="display:none"></div>
		</div>
		<div class="controls">
			<button id="hintBtn">Hint</button>
			<button id="reportLineBtn" class="primary" disabled>
				Click a Line to Report Bug
			</button>
		</div>
	</div>

	<div class="workspace">
		<div class="left-pane">
			<div class="pane-header">
				<span>Execution (→ executed · ⇒ next)</span>
				<span id="activeFileLabel"></span>
			</div>
			<div class="code-container" id="codeContainer">
				<div class="empty-note">Run a file to visualize step-by-step execution.</div>
			</div>
			<div class="output-box">
				<div class="pane-header"><span>Program Output</span></div>
				<pre id="stdoutView"></pre>
			</div>
		</div>

		<div class="viz-pane" id="vizPane">
			<div class="viz-grid" id="vizGrid">
				<svg id="arrowSvg"></svg>
				<div>
					<div class="col-title">Frames</div>
					<div id="framesCol"></div>
				</div>
				<div>
					<div class="col-title">Objects (Heap)</div>
					<div id="heapCol"></div>
				</div>
			</div>
		</div>
	</div>

<script nonce="${nonce}">
	const vscode = acquireVsCodeApi();
	let traceData = null;
	let currentIndex = 0;
	let playTimer = null;
	let bugHuntState = null;
	let selectedSuspectLine = null;
	let currentStepFileName = '';

	const fileTitle = document.getElementById('fileTitle');
	const langBadge = document.getElementById('langBadge');
	const activeFileLabel = document.getElementById('activeFileLabel');
	const firstBtn = document.getElementById('firstBtn');
	const prevBtn = document.getElementById('prevBtn');
	const playBtn = document.getElementById('playBtn');
	const nextBtn = document.getElementById('nextBtn');
	const lastBtn = document.getElementById('lastBtn');
	const stepSlider = document.getElementById('stepSlider');
	const stepLabel = document.getElementById('stepLabel');
	const toggleStdinBtn = document.getElementById('toggleStdinBtn');
	const stdinBar = document.getElementById('stdinBar');
	const stdinInput = document.getElementById('stdinInput');
	const applyStdinBtn = document.getElementById('applyStdinBtn');
	const rerunBtn = document.getElementById('rerunBtn');
	const banner = document.getElementById('banner');
	const bugHuntBar = document.getElementById('bugHuntBar');
	const bugHuntTitle = document.getElementById('bugHuntTitle');
	const bugHuntSymptom = document.getElementById('bugHuntSymptom');
	const bugHuntHint = document.getElementById('bugHuntHint');
	const bugHuntFeedback = document.getElementById('bugHuntFeedback');
	const hintBtn = document.getElementById('hintBtn');
	const reportLineBtn = document.getElementById('reportLineBtn');
	const codeContainer = document.getElementById('codeContainer');
	const stdoutView = document.getElementById('stdoutView');
	const framesCol = document.getElementById('framesCol');
	const heapCol = document.getElementById('heapCol');
	const vizPane = document.getElementById('vizPane');
	const vizGrid = document.getElementById('vizGrid');
	const arrowSvg = document.getElementById('arrowSvg');

	function stopPlayback() {
		if (playTimer) {
			clearInterval(playTimer);
			playTimer = null;
			playBtn.textContent = 'Play';
		}
	}

	function togglePlayback() {
		if (!traceData || traceData.steps.length === 0) return;
		if (playTimer) {
			stopPlayback();
			return;
		}
		if (currentIndex >= traceData.steps.length - 1) {
			currentIndex = 0;
			renderStep(true);
		}
		playBtn.textContent = 'Pause';
		playTimer = setInterval(() => {
			if (!traceData || currentIndex >= traceData.steps.length - 1) {
				stopPlayback();
				return;
			}
			currentIndex += 1;
			renderStep(true);
		}, 550);
	}

	function goTo(index) {
		if (!traceData || traceData.steps.length === 0) return;
		currentIndex = Math.max(0, Math.min(traceData.steps.length - 1, index));
		renderStep(true);
	}

	firstBtn.addEventListener('click', () => { stopPlayback(); goTo(0); });
	prevBtn.addEventListener('click', () => { stopPlayback(); goTo(currentIndex - 1); });
	nextBtn.addEventListener('click', () => { stopPlayback(); goTo(currentIndex + 1); });
	lastBtn.addEventListener('click', () => { stopPlayback(); goTo((traceData?.steps.length ?? 1) - 1); });
	playBtn.addEventListener('click', togglePlayback);
	stepSlider.addEventListener('input', () => { stopPlayback(); goTo(Number(stepSlider.value)); });
	toggleStdinBtn.addEventListener('click', () => stdinBar.classList.toggle('open'));
	applyStdinBtn.addEventListener('click', () => {
		stopPlayback();
		vscode.postMessage({ type: 'rerun', stdin: stdinInput.value });
	});
	rerunBtn.addEventListener('click', () => {
		stopPlayback();
		vscode.postMessage({ type: 'rerun', stdin: stdinInput.value });
	});

	hintBtn.addEventListener('click', () => {
		vscode.postMessage({ type: 'unlockBugHuntHint' });
	});

	reportLineBtn.addEventListener('click', () => {
		if (!selectedSuspectLine || !currentStepFileName) return;
		vscode.postMessage({
			type: 'reportCulpritLine',
			fileName: currentStepFileName,
			line: selectedSuspectLine,
		});
	});

	window.addEventListener('keydown', (e) => {
		if (document.activeElement === stdinInput) return;
		if (e.key === 'ArrowRight') { stopPlayback(); goTo(currentIndex + 1); }
		else if (e.key === 'ArrowLeft') { stopPlayback(); goTo(currentIndex - 1); }
		else if (e.key === 'Home') { stopPlayback(); goTo(0); }
		else if (e.key === 'End') { stopPlayback(); goTo((traceData?.steps.length ?? 1) - 1); }
		else if (e.key === ' ') { e.preventDefault(); togglePlayback(); }
	});

	function renderBugHuntBar() {
		if (!bugHuntState || !bugHuntState.active) {
			bugHuntBar.className = 'bughunt-bar';
			return;
		}
		bugHuntBar.className =
			'bughunt-bar active' + (bugHuntState.solved ? ' solved' : '');
		bugHuntTitle.textContent = bugHuntState.solved
			? 'BUG HUNT SOLVED — ' + bugHuntState.title
			: 'BUG HUNT — ' + bugHuntState.title + ' (Attempts: ' + bugHuntState.attempts + ')';
		bugHuntSymptom.textContent = bugHuntState.symptom;

		if (bugHuntState.hint) {
			bugHuntHint.style.display = 'block';
			bugHuntHint.textContent = 'Hint: ' + bugHuntState.hint;
			hintBtn.style.display = 'none';
		} else {
			bugHuntHint.style.display = 'none';
			hintBtn.style.display = bugHuntState.solved ? 'none' : 'inline-block';
		}

		if (bugHuntState.lastMessage) {
			bugHuntFeedback.style.display = 'block';
			bugHuntFeedback.className =
				'bughunt-feedback ' + (bugHuntState.lastResult || '');
			bugHuntFeedback.textContent = bugHuntState.lastMessage;
		} else {
			bugHuntFeedback.style.display = 'none';
		}

		if (bugHuntState.solved) {
			reportLineBtn.disabled = true;
			reportLineBtn.textContent = 'Culprit Found (Line ' + bugHuntState.solvedLine + ')';
		} else if (selectedSuspectLine) {
			reportLineBtn.disabled = false;
			reportLineBtn.textContent = 'Report Line ' + selectedSuspectLine + ' as Culprit';
		} else {
			reportLineBtn.disabled = true;
			reportLineBtn.textContent = 'Click a Line to Report Bug';
		}
	}

	function createValueEl(val) {
		const span = document.createElement('span');
		if (val === null) {
			span.className = 'val-prim val-none';
			span.textContent = traceData?.language === 'Python' ? 'None' : 'null';
			return span;
		}
		if (typeof val === 'boolean') {
			span.className = 'val-prim val-bool';
			span.textContent = traceData?.language === 'Python'
				? (val ? 'True' : 'False')
				: String(val);
			return span;
		}
		if (typeof val === 'number') {
			span.className = 'val-prim val-num';
			span.textContent = String(val);
			return span;
		}
		if (typeof val === 'string') {
			span.className = 'val-prim val-str';
			span.textContent = JSON.stringify(val);
			return span;
		}
		if (typeof val === 'object' && val.ref) {
			span.className = 'ptr-dot';
			span.dataset.ref = val.ref;
			span.textContent = '●';
			span.title = 'Reference ' + val.ref;
			return span;
		}
		if (typeof val === 'object' && val.special) {
			span.className = 'val-prim val-none';
			span.textContent = val.special;
			return span;
		}
		span.textContent = String(val);
		return span;
	}

	function renderCode(code, curLine, prevLine, shouldScroll) {
		codeContainer.replaceChildren();
		const lines = (code || '').split(/\\r?\\n/);
		lines.forEach((lineText, idx) => {
			const lineNo = idx + 1;
			const row = document.createElement('div');
			row.className = 'code-line' + (lineNo === curLine ? ' current' : '');

			if (bugHuntState && bugHuntState.active) {
				row.classList.add('clickable');
				if (bugHuntState.solved && lineNo === bugHuntState.solvedLine) {
					row.classList.add('culprit-solved');
				} else if (!bugHuntState.solved && lineNo === selectedSuspectLine) {
					row.classList.add('suspect');
				}
				row.addEventListener('click', () => {
					if (bugHuntState && bugHuntState.solved) return;
					selectedSuspectLine = lineNo;
					renderBugHuntBar();
					renderStep(false);
				});
			}

			const arrow = document.createElement('span');
			if (lineNo === curLine) {
				arrow.className = 'gutter-arrow cur';
				arrow.textContent = '⇒';
			} else if (lineNo === prevLine) {
				arrow.className = 'gutter-arrow prev';
				arrow.textContent = '→';
			} else {
				arrow.className = 'gutter-arrow';
				arrow.textContent = '';
			}

			const num = document.createElement('span');
			num.className = 'line-num';
			num.textContent = String(lineNo);

			const text = document.createElement('span');
			text.textContent = lineText || ' ';

			row.append(arrow, num, text);
			codeContainer.appendChild(row);

			if (shouldScroll && lineNo === curLine) {
				row.scrollIntoView({ block: 'nearest' });
			}
		});
	}

	function renderFrameCard(title, varsMap, prevVarsMap, isActive, returnVal) {
		const card = document.createElement('div');
		card.className = 'frame-card' + (isActive ? ' active' : '');

		const header = document.createElement('div');
		header.className = 'card-title';
		header.textContent = title;
		card.appendChild(header);

		const entries = Object.entries(varsMap || {});
		if (entries.length === 0 && returnVal === undefined) {
			const empty = document.createElement('div');
			empty.className = 'empty-note';
			empty.textContent = '(empty)';
			card.appendChild(empty);
			return card;
		}

		const table = document.createElement('table');
		table.className = 'var-table';

		for (const [k, v] of entries) {
			const tr = document.createElement('tr');
			const prevSerialized = prevVarsMap ? JSON.stringify(prevVarsMap[k]) : undefined;
			if (prevVarsMap && prevSerialized !== JSON.stringify(v)) {
				tr.className = 'changed';
			}
			const tdName = document.createElement('td');
			tdName.className = 'var-name';
			tdName.textContent = k;

			const tdVal = document.createElement('td');
			tdVal.appendChild(createValueEl(v));
			tr.append(tdName, tdVal);
			table.appendChild(tr);
		}

		if (returnVal !== undefined) {
			const tr = document.createElement('tr');
			tr.className = 'changed';
			const tdName = document.createElement('td');
			tdName.className = 'var-name';
			tdName.textContent = 'Return value';
			const tdVal = document.createElement('td');
			tdVal.appendChild(createValueEl(returnVal));
			tr.append(tdName, tdVal);
			table.appendChild(tr);
		}

		card.appendChild(table);
		return card;
	}

	function renderHeapObject(obj) {
		const card = document.createElement('div');
		card.className = 'heap-card';
		card.dataset.objId = obj.id;

		const header = document.createElement('div');
		header.className = 'card-title';
		header.textContent = obj.name ? obj.type + ' · ' + obj.name : obj.type;
		card.appendChild(header);

		if (obj.type === 'list' || obj.type === 'tuple' || obj.type === 'set') {
			const row = document.createElement('div');
			row.className = 'seq-row';
			const items = obj.items || [];
			if (items.length === 0) {
				const empty = document.createElement('div');
				empty.className = 'empty-note';
				empty.textContent = 'empty ' + obj.type;
				card.appendChild(empty);
			} else {
				items.forEach((item, idx) => {
					const cell = document.createElement('div');
					cell.className = 'seq-cell';
					if (obj.type !== 'set') {
						const idxEl = document.createElement('div');
						idxEl.className = 'seq-idx';
						idxEl.textContent = String(idx);
						cell.appendChild(idxEl);
					}
					const valEl = document.createElement('div');
					valEl.className = 'seq-val';
					valEl.appendChild(createValueEl(item));
					cell.appendChild(valEl);
					row.appendChild(cell);
				});
				card.appendChild(row);
			}
			return card;
		}

		if (obj.type === 'dict') {
			const table = document.createElement('table');
			table.className = 'var-table';
			const entries = obj.entries || [];
			if (entries.length === 0) {
				const empty = document.createElement('div');
				empty.className = 'empty-note';
				empty.textContent = 'empty dict';
				card.appendChild(empty);
				return card;
			}
			for (const [k, v] of entries) {
				const tr = document.createElement('tr');
				const tdK = document.createElement('td');
				tdK.className = 'var-name';
				tdK.appendChild(createValueEl(k));
				const tdV = document.createElement('td');
				tdV.appendChild(createValueEl(v));
				tr.append(tdK, tdV);
				table.appendChild(tr);
			}
			card.appendChild(table);
			return card;
		}

		if (obj.type === 'instance') {
			const table = document.createElement('table');
			table.className = 'var-table';
			const attrs = obj.attrs || [];
			if (attrs.length === 0) {
				const empty = document.createElement('div');
				empty.className = 'empty-note';
				empty.textContent = 'no attributes';
				card.appendChild(empty);
				return card;
			}
			for (const [k, v] of attrs) {
				const tr = document.createElement('tr');
				const tdK = document.createElement('td');
				tdK.className = 'var-name';
				tdK.textContent = k;
				const tdV = document.createElement('td');
				tdV.appendChild(createValueEl(v));
				tr.append(tdK, tdV);
				table.appendChild(tr);
			}
			card.appendChild(table);
			return card;
		}

		const note = document.createElement('div');
		note.className = 'empty-note';
		note.textContent = obj.name || obj.type;
		card.appendChild(note);
		return card;
	}

	function drawArrows() {
		arrowSvg.replaceChildren();
		const gridRect = vizGrid.getBoundingClientRect();
		arrowSvg.setAttribute('width', String(vizGrid.scrollWidth));
		arrowSvg.setAttribute('height', String(vizGrid.scrollHeight));

		const defs = document.createElementNS('http://www.w3.org/2000/svg', 'defs');
		const marker = document.createElementNS('http://www.w3.org/2000/svg', 'marker');
		marker.setAttribute('id', 'arrowhead');
		marker.setAttribute('markerWidth', '8');
		marker.setAttribute('markerHeight', '6');
		marker.setAttribute('refX', '7');
		marker.setAttribute('refY', '3');
		marker.setAttribute('orient', 'auto');
		const poly = document.createElementNS('http://www.w3.org/2000/svg', 'polygon');
		poly.setAttribute('points', '0 0, 8 3, 0 6');
		poly.setAttribute('fill', '#61afef');
		marker.appendChild(poly);
		defs.appendChild(marker);
		arrowSvg.appendChild(defs);

		const dots = vizGrid.querySelectorAll('.ptr-dot[data-ref]');
		for (const dot of dots) {
			const targetId = dot.getAttribute('data-ref');
			const target = vizGrid.querySelector('.heap-card[data-obj-id="' + targetId + '"]');
			if (!target) continue;

			const r1 = dot.getBoundingClientRect();
			const r2 = target.getBoundingClientRect();

			const x1 = r1.left + r1.width / 2 - gridRect.left;
			const y1 = r1.top + r1.height / 2 - gridRect.top;
			const x2 = r2.left - gridRect.left - 3;
			const y2 = r2.top + 16 - gridRect.top;
			const dx = Math.max(36, Math.abs(x2 - x1) * 0.45);

			const path = document.createElementNS('http://www.w3.org/2000/svg', 'path');
			path.setAttribute(
				'd',
				'M ' + x1 + ' ' + y1 + ' C ' + (x1 + dx) + ' ' + y1 + ', ' + (x2 - dx) + ' ' + y2 + ', ' + x2 + ' ' + y2
			);
			path.setAttribute('fill', 'none');
			path.setAttribute('stroke', '#61afef');
			path.setAttribute('stroke-width', '1.6');
			path.setAttribute('opacity', '0.85');
			path.setAttribute('marker-end', 'url(#arrowhead)');
			arrowSvg.appendChild(path);
		}
	}

	function renderStep(shouldScroll = true) {
		if (!traceData) return;
		const steps = traceData.steps;
		const total = steps.length;

		stepSlider.max = String(Math.max(0, total - 1));
		stepSlider.value = String(currentIndex);
		stepLabel.textContent = total > 0 ? (currentIndex + 1) + ' / ' + total : '0 / 0';

		firstBtn.disabled = total === 0 || currentIndex === 0;
		prevBtn.disabled = total === 0 || currentIndex === 0;
		nextBtn.disabled = total === 0 || currentIndex >= total - 1;
		lastBtn.disabled = total === 0 || currentIndex >= total - 1;
		playBtn.disabled = total <= 1;

		if (total === 0) {
			currentStepFileName = traceData.fileName || '';
			activeFileLabel.textContent = currentStepFileName;
			renderCode(traceData.code || '', -1, -1, false);
			framesCol.replaceChildren();
			heapCol.replaceChildren();
			arrowSvg.replaceChildren();
			if (traceData.error) {
				banner.className = 'banner error';
				banner.textContent = traceData.error;
			}
			return;
		}

		const step = steps[currentIndex];
		const prevStep = currentIndex > 0 ? steps[currentIndex - 1] : null;
		const sameFileAsPrev = prevStep && prevStep.filePath === step.filePath;

		if (step.exceptionMsg) {
			banner.className = 'banner error';
			banner.textContent = 'Exception on line ' + step.line + ': ' + step.exceptionMsg;
		} else if (traceData.error) {
			banner.className = 'banner error';
			banner.textContent = traceData.error;
		} else if (traceData.truncated) {
			banner.className = 'banner warn';
			banner.textContent = 'Trace reached the step limit (stopped early to keep visualization responsive).';
		} else {
			banner.className = 'banner';
			banner.textContent = '';
		}

		const sourceCode =
			(traceData.files && traceData.files[step.filePath]) || traceData.code || '';
		currentStepFileName = step.fileName || traceData.fileName || '';
		activeFileLabel.textContent = currentStepFileName;
		renderCode(
			sourceCode,
			step.line,
			sameFileAsPrev ? prevStep.line : -1,
			shouldScroll
		);
		stdoutView.textContent = step.stdout || '';

		framesCol.replaceChildren();
		const hasGlobals =
			traceData.language === 'Python' ||
			Object.keys(step.globals || {}).length > 0;
		if (hasGlobals) {
			framesCol.appendChild(
				renderFrameCard(
					'Global frame',
					step.globals,
					prevStep ? prevStep.globals : null,
					step.stack.length === 0,
					undefined
				)
			);
		}

		step.stack.forEach((frame, idx) => {
			const prevFrame =
				prevStep &&
				prevStep.stack[idx] &&
				prevStep.stack[idx].funcName === frame.funcName
					? prevStep.stack[idx]
					: null;
			const loc = frame.fileName
				? frame.fileName + ':' + frame.line
				: 'line ' + frame.line;
			framesCol.appendChild(
				renderFrameCard(
					frame.funcName + ' (' + loc + ')',
					frame.locals,
					prevFrame ? prevFrame.locals : null,
					idx === step.stack.length - 1,
					frame.returnValue
				)
			);
		});

		heapCol.replaceChildren();
		const heapValues = Object.values(step.heap || {});
		if (heapValues.length === 0) {
			const empty = document.createElement('div');
			empty.className = 'empty-note';
			empty.textContent = 'No heap objects in this step.';
			heapCol.appendChild(empty);
		} else {
			for (const obj of heapValues) {
				heapCol.appendChild(renderHeapObject(obj));
			}
		}

		requestAnimationFrame(drawArrows);
	}

	window.addEventListener('resize', () => requestAnimationFrame(drawArrows));
	vizPane.addEventListener('scroll', () => requestAnimationFrame(drawArrows));

	window.addEventListener('message', (event) => {
		const msg = event.data;
		if (msg.type === 'bugHuntState') {
			bugHuntState = msg.state;
			renderBugHuntBar();
			if (traceData) renderStep(false);
			return;
		}
		if (msg.type === 'loading') {
			stopPlayback();
			banner.className = 'banner warn';
			banner.textContent =
				'Tracing ' + (msg.language || 'code') + ' execution for ' + (msg.displayName || 'last run') + '...';
			return;
		}
		if (msg.type === 'traceResult') {
			stopPlayback();
			traceData = msg.result;
			selectedSuspectLine = null;
			if (typeof msg.stdin === 'string') {
				stdinInput.value = msg.stdin;
			}
			fileTitle.textContent = traceData.fileName || 'Code Visualizer';
			langBadge.textContent = traceData.language || 'Code';
			langBadge.style.display = 'inline-block';

			toggleStdinBtn.style.display = traceData.supportsStdin ? 'inline-block' : 'none';
			if (!traceData.supportsStdin) {
				stdinBar.classList.remove('open');
			}

			currentIndex = 0;
			renderBugHuntBar();
			renderStep(true);
		}
	});

	vscode.postMessage({ type: 'ready' });
</script>
</body>
</html>
		`;
	}
}