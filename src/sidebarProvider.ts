import * as vscode from 'vscode';
import { randomBytes } from 'crypto';
import { BugHuntPublicState } from './bugHuntManager';

export interface SidebarFile {
	id: string;
	name: string;
	type: 'text/plain' | 'application/pdf';
	content: Uint8Array;
}

export interface SidebarContent {
	text: string;
	files: SidebarFile[];
}

export interface VisualizerSidebarTarget {
	displayName: string;
	language: string;
}

export class SidebarProvider implements vscode.WebviewViewProvider {
	private view?: vscode.WebviewView;
	private viewReady = false;
	private currentContent: SidebarContent = {
		text: '',
		files: [],
	};
	private liveShareSignedIn = false;
	private liveShareActive = false;
	private visualizerTarget: VisualizerSidebarTarget | null = null;
	private bugHuntState?: BugHuntPublicState;
	private onSignInLiveShare?: () => void;
	private onRequestLiveShare?: () => void;
	private onOpenCodeVisualizer?: () => void;

	constructor(
		onSignInLiveShare?: () => void,
		onRequestLiveShare?: () => void,
		onOpenCodeVisualizer?: () => void
	) {
		this.onSignInLiveShare = onSignInLiveShare;
		this.onRequestLiveShare = onRequestLiveShare;
		this.onOpenCodeVisualizer = onOpenCodeVisualizer;
	}

	resolveWebviewView(webviewView: vscode.WebviewView): void {
		this.view = webviewView;
		this.viewReady = false;

		webviewView.webview.options = {
			enableScripts: true,
		};

		webviewView.webview.html = this.getHtml();

		webviewView.onDidDispose(() => {
			if (this.view === webviewView) {
				this.view = undefined;
				this.viewReady = false;
			}
		});

		webviewView.webview.onDidReceiveMessage((msg: { type?: string }) => {
			if (msg.type === 'ready') {
				this.viewReady = true;
				void this.sendContent();
				void this.sendLiveShareState();
				void this.sendVisualizerState();
				void this.sendBugHuntState();
				return;
			}
			if (msg.type === 'signInLiveShare' && this.onSignInLiveShare) {
				this.onSignInLiveShare();
				return;
			}
			if (msg.type === 'startLiveShare' && this.onRequestLiveShare) {
				this.onRequestLiveShare();
				return;
			}
			if (msg.type === 'openCodeVisualizer' && this.onOpenCodeVisualizer) {
				this.onOpenCodeVisualizer();
			}
		});
	}

	updateContent(content: SidebarContent): void {
		this.currentContent = content;
		void this.sendContent();
	}

	setLiveShareActive(active: boolean): void {
		this.liveShareActive = active;
		void this.sendLiveShareState();
	}

	setLiveShareSignedIn(signedIn: boolean): void {
		this.liveShareSignedIn = signedIn;
		void this.sendLiveShareState();
	}

	setVisualizerTarget(target: VisualizerSidebarTarget | null): void {
		this.visualizerTarget = target;
		void this.sendVisualizerState();
	}

	setBugHuntState(state: BugHuntPublicState): void {
		this.bugHuntState = state;
		void this.sendBugHuntState();
	}

	private async sendLiveShareState(): Promise<void> {
		if (!this.view || !this.viewReady) return;
		await this.view.webview.postMessage({
			type: 'liveShareState',
			signedIn: this.liveShareSignedIn,
			active: this.liveShareActive,
		});
	}

	private async sendVisualizerState(): Promise<void> {
		if (!this.view || !this.viewReady) return;
		await this.view.webview.postMessage({
			type: 'visualizerState',
			target: this.visualizerTarget,
		});
	}

	private async sendBugHuntState(): Promise<void> {
		if (!this.view || !this.viewReady || !this.bugHuntState) return;
		await this.view.webview.postMessage({
			type: 'bugHuntState',
			state: this.bugHuntState,
		});
	}

	private async sendContent(): Promise<void> {
		if (!this.view || !this.viewReady) return;

		const files = this.currentContent.files.map((file) => ({
			id: file.id,
			name: file.name,
			type: file.type,
			text:
				file.type === 'text/plain'
					? new TextDecoder('utf-8').decode(file.content)
					: undefined,
			pdfBase64:
				file.type === 'application/pdf'
					? Buffer.from(file.content).toString('base64')
					: undefined,
		}));

		await this.view.webview.postMessage({
			type: 'updateContent',
			text: this.currentContent.text,
			files,
		});
	}

	private getHtml(): string {
		const nonce = randomBytes(16).toString('hex');

		return /* html */ `
			<!DOCTYPE html>
			<html lang="en">
			<head>
				<meta charset="UTF-8">
				<meta
					http-equiv="Content-Security-Policy"
					content="default-src 'none'; style-src ${
						this.view?.webview.cspSource
					} 'unsafe-inline'; script-src 'nonce-${nonce}';"
				>
				<meta name="viewport" content="width=device-width, initial-scale=1.0">

				<style>
					body {
						padding: 10px;
						color: var(--vscode-foreground);
						font-family: var(--vscode-font-family);
					}
					h3 { margin-top: 0; margin-bottom: 8px; }
					.primary-button {
						display: block;
						width: 100%;
						padding: 8px 10px;
						font-weight: 600;
						color: var(--vscode-button-foreground);
						background: var(--vscode-button-background);
						border: none;
						border-radius: 4px;
						cursor: pointer;
					}
					.primary-button:hover {
						background: var(--vscode-button-hoverBackground);
					}
					.file-button {
						display: block;
						width: 100%;
						padding: 7px;
						margin: 4px 0;
						text-align: left;
						color: var(--vscode-foreground);
						background: var(--vscode-button-secondaryBackground);
						border: none;
						cursor: pointer;
					}
					.file-button:hover {
						background: var(--vscode-button-secondaryHoverBackground);
					}
					pre {
						white-space: pre-wrap;
						overflow-wrap: anywhere;
						font-family: var(--vscode-font-family);
						margin: 0;
					}
					.section { margin-bottom: 18px; }
					.status-note {
						margin-top: 6px;
						font-size: 12px;
						opacity: 0.85;
					}
					.bughunt-card {
						display: none;
						padding: 10px;
						border-radius: 6px;
						border: 1px solid rgba(224, 108, 117, 0.45);
						background: rgba(224, 108, 117, 0.10);
					}
					.bughunt-card.active { display: block; }
					.bughunt-card.solved {
						border-color: rgba(152, 195, 121, 0.55);
						background: rgba(152, 195, 121, 0.12);
					}
					.bughunt-symptom {
						font-size: 12px;
						margin-bottom: 6px;
					}
				</style>
			</head>

			<body>
				<div class="section bughunt-card" id="bugHuntSection">
					<h3 id="sidebarBugTitle" style="margin-bottom:4px;">Bug Hunt</h3>
					<div id="sidebarBugSymptom" class="bughunt-symptom"></div>
					<div id="sidebarBugStatus" class="status-note"></div>
				</div>

				<div class="section">
					<h3>Assignment Description</h3>
					<pre id="descriptionText">No assignment description loaded yet.</pre>
				</div>

				<div class="section">
					<h3>Code Visualizer</h3>
					<button id="visualizerBtn" class="primary-button">
						Visualize Code Execution
					</button>
					<div id="visualizerStatus" class="status-note">
						Run Python, C++, C#, Java, or JS to inspect step-by-step stack frames &amp; heap memory.
					</div>
				</div>

				<div class="section">
					<h3>Mentor Live Help</h3>
					<button id="liveShareBtn" class="primary-button">
						Sign in to Live Share
					</button>
					<div id="liveShareStatus" class="status-note"></div>
				</div>

				<div class="section">
					<h3>Files</h3>
					<div id="fileList">No files attached.</div>
				</div>

				<div class="section">
					<h3>File Contents</h3>
					<pre id="fileContent">Select a file to view it.</pre>
				</div>

				<script nonce="${nonce}">
					const vscode = acquireVsCodeApi();
					const bugHuntSection = document.getElementById('bugHuntSection');
					const sidebarBugTitle = document.getElementById('sidebarBugTitle');
					const sidebarBugSymptom = document.getElementById('sidebarBugSymptom');
					const sidebarBugStatus = document.getElementById('sidebarBugStatus');
					const descriptionText = document.getElementById('descriptionText');
					const fileList = document.getElementById('fileList');
					const fileContent = document.getElementById('fileContent');
					const liveShareBtn = document.getElementById('liveShareBtn');
					const liveShareStatus = document.getElementById('liveShareStatus');
					const visualizerBtn = document.getElementById('visualizerBtn');
					const visualizerStatus = document.getElementById('visualizerStatus');
					let liveShareSignedIn = false;

					visualizerBtn.addEventListener('click', () => {
						vscode.postMessage({ type: 'openCodeVisualizer' });
					});

					liveShareBtn.addEventListener('click', () => {
						if (!liveShareSignedIn) {
							liveShareStatus.textContent = 'Opening Live Share sign-in...';
							vscode.postMessage({ type: 'signInLiveShare' });
							return;
						}

						liveShareStatus.textContent = 'Starting Live Share session...';
						vscode.postMessage({ type: 'startLiveShare' });
					});

					vscode.postMessage({ type: 'ready' });

					window.addEventListener('message', event => {
						const message = event.data;

						if (message.type === 'bugHuntState') {
							const s = message.state;
							if (!s || !s.active) {
								bugHuntSection.className = 'section bughunt-card';
								return;
							}
							bugHuntSection.className =
								'section bughunt-card active' + (s.solved ? ' solved' : '');
							sidebarBugTitle.textContent =
								(s.solved ? 'SOLVED: ' : 'BUG HUNT: ') + s.title;
							sidebarBugSymptom.textContent = s.symptom;
							sidebarBugStatus.textContent = s.solved
								? 'Culprit caught on ' + s.targetFile + ':' + s.solvedLine + ' (' + s.attempts + ' attempt(s)). Fix it and re-run!'
								: 'Run ' + s.targetFile + ', open Code Visualizer, and click the culprit line.';
							return;
						}

						if (message.type === 'visualizerState') {
							if (message.target) {
								visualizerBtn.textContent =
									'Visualize Last Run (' +
									message.target.displayName +
									' · ' +
									message.target.language +
									')';
								visualizerStatus.textContent =
									'Ready after your last ' +
									message.target.language +
									' run. Click to step through memory & variables.';
							} else {
								visualizerBtn.textContent = 'Visualize Code Execution';
								visualizerStatus.textContent =
									'Run Python, C++, C#, Java, or JS to inspect step-by-step stack frames & heap memory.';
							}
							return;
						}

						if (message.type === 'liveShareState') {
							liveShareSignedIn = message.signedIn === true;
							liveShareBtn.textContent = message.active
								? 'Resend Live Share Link to Mentor'
								: liveShareSignedIn
									? 'Share Code with Mentor (Live Share)'
									: 'Sign in to Live Share';
							liveShareStatus.textContent = message.active
								? 'Live Share is active — your mentor has been notified.'
								: liveShareSignedIn
									? 'Signed in. Click to share your code with your mentor.'
									: '';
							return;
						}

						if (message.type !== 'updateContent') {
							return;
						}

						descriptionText.textContent =
							message.text || 'No assignment description provided.';

						fileList.replaceChildren();
						fileContent.textContent = 'Select a file to view it.';

						if (!message.files || message.files.length === 0) {
							fileList.textContent = 'No files attached.';
							return;
						}

						for (const file of message.files) {
							const button = document.createElement('button');
							button.className = 'file-button';
							button.textContent = file.name;

							button.addEventListener('click', () => {
								if (file.type === 'text/plain') {
									fileContent.textContent =
										file.text || 'This file is empty.';
								} else {
									fileContent.textContent =
										'PDF selected. PDF rendering will be added next.';
								}
							});

							fileList.appendChild(button);
						}
					});
				</script>
			</body>
			</html>
		`;
	}
}