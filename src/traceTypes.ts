export type TracePrimitive = string | number | boolean | null;
export type TraceValue =
	| TracePrimitive
	| { ref: string }
	| { special: string };

export interface HeapObject {
	id: string;
	type: 'list' | 'tuple' | 'set' | 'dict' | 'instance' | 'function' | 'class';
	name?: string;
	items?: TraceValue[];
	entries?: [TraceValue, TraceValue][];
	attrs?: [string, TraceValue][];
}

export interface TraceFrame {
	funcName: string;
	line: number;
	fileName?: string;
	locals: Record<string, TraceValue>;
	returnValue?: TraceValue;
}

export interface TraceStep {
	step: number;
	line: number;
	filePath: string;
	fileName: string;
	event: 'step_line' | 'call' | 'return' | 'exception';
	funcName: string;
	globals: Record<string, TraceValue>;
	stack: TraceFrame[];
	heap: Record<string, HeapObject>;
	stdout: string;
	exceptionMsg?: string;
}

export interface TraceResult {
	language: string;
	supportsStdin: boolean;
	filePath: string;
	fileName: string;
	code: string;
	files: Record<string, string>;
	steps: TraceStep[];
	truncated: boolean;
	error?: string;
}