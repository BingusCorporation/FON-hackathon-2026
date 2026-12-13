import * as vscode from 'vscode';
import { execFile } from 'child_process';
import { existsSync, readFileSync, unlinkSync, writeFileSync } from 'fs';
import { basename, dirname, join } from 'path';
import { tmpdir } from 'os';
import { randomUUID } from 'crypto';
import { TraceResult, TraceStep } from './traceTypes';

const TRACE_START = '__CODEMENTOR_TRACE_START__';
const TRACE_END = '__CODEMENTOR_TRACE_END__';

const PYTHON_TRACER_SCRIPT = `
import io
import json
import math
import os
import sys
import types

MAX_STEPS = 400
MAX_ITEMS = 40
MAX_STR = 120

class _TraceLimitReached(Exception):
    pass

def _safe_repr(val):
    try:
        text = repr(val)
    except Exception:
        text = f"<{type(val).__name__}>"
    return text if len(text) <= MAX_STR else text[:MAX_STR] + "..."

def _encode_value(val, heap, depth=0):
    if val is None or isinstance(val, (bool, int)):
        return val
    if isinstance(val, float):
        if math.isnan(val):
            return {"special": "NaN"}
        if math.isinf(val):
            return {"special": "Infinity" if val > 0 else "-Infinity"}
        return val
    if isinstance(val, str):
        return val if len(val) <= MAX_STR else val[:MAX_STR] + "..."
    if depth > 6:
        return {"special": _safe_repr(val)}

    obj_id = str(id(val))
    if obj_id in heap:
        return {"ref": obj_id}

    if isinstance(val, list):
        entry = {"id": obj_id, "type": "list", "items": []}
        heap[obj_id] = entry
        entry["items"] = [_encode_value(x, heap, depth + 1) for x in val[:MAX_ITEMS]]
        if len(val) > MAX_ITEMS:
            entry["items"].append({"special": f"... ({len(val) - MAX_ITEMS} more)"})
        return {"ref": obj_id}

    if isinstance(val, tuple):
        entry = {"id": obj_id, "type": "tuple", "items": []}
        heap[obj_id] = entry
        entry["items"] = [_encode_value(x, heap, depth + 1) for x in val[:MAX_ITEMS]]
        return {"ref": obj_id}

    if isinstance(val, (set, frozenset)):
        entry = {"id": obj_id, "type": "set", "items": []}
        heap[obj_id] = entry
        items = list(val)[:MAX_ITEMS]
        entry["items"] = [_encode_value(x, heap, depth + 1) for x in items]
        return {"ref": obj_id}

    if isinstance(val, dict):
        entry = {"id": obj_id, "type": "dict", "entries": []}
        heap[obj_id] = entry
        pairs = list(val.items())[:MAX_ITEMS]
        entry["entries"] = [
            [_encode_value(k, heap, depth + 1), _encode_value(v, heap, depth + 1)]
            for k, v in pairs
        ]
        return {"ref": obj_id}

    if isinstance(val, (types.FunctionType, types.MethodType)):
        name = getattr(val, "__qualname__", getattr(val, "__name__", "function"))
        heap[obj_id] = {"id": obj_id, "type": "function", "name": f"{name}()"}
        return {"ref": obj_id}

    if isinstance(val, type):
        heap[obj_id] = {"id": obj_id, "type": "class", "name": val.__name__}
        return {"ref": obj_id}

    if hasattr(val, "__dict__") and not isinstance(val, types.ModuleType):
        entry = {"id": obj_id, "type": "instance", "name": type(val).__name__, "attrs": []}
        heap[obj_id] = entry
        attrs = [
            (k, v) for k, v in vars(val).items()
            if not str(k).startswith("__")
        ][:MAX_ITEMS]
        entry["attrs"] = [[str(k), _encode_value(v, heap, depth + 1)] for k, v in attrs]
        return {"ref": obj_id}

    return {"special": _safe_repr(val)}

def _filter_vars(mapping):
    skip = {
        "__builtins__", "__name__", "__doc__", "__package__",
        "__loader__", "__spec__", "__file__", "__cached__", "__annotations__"
    }
    out = {}
    for k, v in mapping.items():
        if k in skip or str(k).startswith("__"):
            continue
        if isinstance(v, types.ModuleType):
            continue
        out[str(k)] = v
    return out

def main():
    target_path = os.path.abspath(sys.argv[1])
    target_norm = os.path.normcase(target_path)
    target_name = os.path.basename(target_path)
    with open(target_path, "r", encoding="utf-8") as f:
        source_code = f.read()

    steps = []
    truncated = False
    error_msg = None
    stdout_buf = io.StringIO()
    real_stdout = sys.stdout
    real_stderr = sys.stderr

    def snapshot(frame, event_name, arg=None):
        nonlocal truncated
        if len(steps) >= MAX_STEPS:
            truncated = True
            raise _TraceLimitReached()

        heap = {}
        raw_globals = _filter_vars(frame.f_globals)
        encoded_globals = {
            k: _encode_value(v, heap) for k, v in raw_globals.items()
        }

        frames = []
        cur = frame
        while cur is not None:
            fn = os.path.normcase(os.path.abspath(cur.f_code.co_filename))
            if fn == target_norm and cur.f_code.co_name != "<module>":
                frames.append(cur)
            cur = cur.f_back
        frames.reverse()

        stack = []
        for idx, fr in enumerate(frames):
            raw_locals = _filter_vars(fr.f_locals)
            entry = {
                "funcName": fr.f_code.co_name,
                "line": fr.f_lineno,
                "fileName": target_name,
                "locals": {
                    k: _encode_value(v, heap) for k, v in raw_locals.items()
                },
            }
            if event_name == "return" and idx == len(frames) - 1:
                entry["returnValue"] = _encode_value(arg, heap)
            stack.append(entry)

        step_obj = {
            "step": len(steps) + 1,
            "line": frame.f_lineno,
            "filePath": target_path,
            "fileName": target_name,
            "event": event_name,
            "funcName": frame.f_code.co_name,
            "globals": encoded_globals,
            "stack": stack,
            "heap": heap,
            "stdout": stdout_buf.getvalue(),
        }
        if event_name == "exception" and arg is not None:
            exc_type, exc_val, _ = arg
            step_obj["exceptionMsg"] = f"{exc_type.__name__}: {exc_val}"

        steps.append(step_obj)

    def trace_func(frame, event, arg):
        fn = os.path.normcase(os.path.abspath(frame.f_code.co_filename))
        if fn != target_norm:
            return None
        if event == "line":
            snapshot(frame, "step_line")
        elif event == "call" and frame.f_code.co_name != "<module>":
            snapshot(frame, "call")
        elif event == "return" and frame.f_code.co_name != "<module>":
            snapshot(frame, "return", arg)
        elif event == "exception":
            if arg and arg[0] is _TraceLimitReached:
                return None
            snapshot(frame, "exception", arg)
        return trace_func

    user_globals = {"__name__": "__main__", "__file__": target_path}
    sys.path.insert(0, os.path.dirname(target_path))

    try:
        code_obj = compile(source_code, target_path, "exec")
        sys.stdout = stdout_buf
        sys.stderr = stdout_buf
        sys.settrace(trace_func)
        exec(code_obj, user_globals, user_globals)
        sys.settrace(None)
        if len(steps) < MAX_STEPS:
            heap = {}
            raw_globals = _filter_vars(user_globals)
            steps.append({
                "step": len(steps) + 1,
                "line": steps[-1]["line"] if steps else 1,
                "filePath": target_path,
                "fileName": target_name,
                "event": "return",
                "funcName": "<module>",
                "globals": {k: _encode_value(v, heap) for k, v in raw_globals.items()},
                "stack": [],
                "heap": heap,
                "stdout": stdout_buf.getvalue(),
            })
    except _TraceLimitReached:
        sys.settrace(None)
    except SyntaxError as e:
        sys.settrace(None)
        error_msg = f"SyntaxError on line {e.lineno}: {e.msg}"
    except Exception as e:
        sys.settrace(None)
        error_msg = f"{type(e).__name__}: {e}"
    finally:
        sys.settrace(None)
        sys.stdout = real_stdout
        sys.stderr = real_stderr

    payload = {
        "steps": steps,
        "truncated": truncated,
        "error": error_msg,
    }
    real_stdout.write("\\n${TRACE_START}\\n")
    real_stdout.write(json.dumps(payload))
    real_stdout.write("\\n${TRACE_END}\\n")
    real_stdout.flush()

if __name__ == "__main__":
    main()
`;

function getPythonCandidates(): string[] {
	const candidates: string[] = [];
	const configured = vscode.workspace
		.getConfiguration('python')
		.get<string>('defaultInterpreterPath');
	if (configured && configured.trim().length > 0 && existsSync(configured)) {
		candidates.push(configured.trim());
	}

	if (process.platform === 'win32') {
		candidates.push('python', 'py', 'python3');
	} else {
		candidates.push('python3', 'python');
	}
	return candidates;
}

function runWithInterpreter(
	pythonCmd: string,
	tracerFile: string,
	targetFile: string,
	stdinInput: string
): Promise<{ stdout: string; stderr: string }> {
	return new Promise((resolve, reject) => {
		const child = execFile(
			pythonCmd,
			[tracerFile, targetFile],
			{
				cwd: dirname(targetFile),
				timeout: 10_000,
				maxBuffer: 12 * 1024 * 1024,
				env: {
					...process.env,
					PYTHONIOENCODING: 'utf-8',
					PYTHONDONTWRITEBYTECODE: '1',
				},
			},
			(err, stdout, stderr) => {
				if (err && (err as NodeJS.ErrnoException).code === 'ENOENT') {
					reject(err);
					return;
				}
				if (err && stdout.includes(TRACE_START)) {
					resolve({ stdout, stderr });
					return;
				}
				if (err) {
					reject(new Error(stderr.trim() || err.message));
					return;
				}
				resolve({ stdout, stderr });
			}
		);

		if (child.stdin) {
			child.stdin.write(stdinInput);
			child.stdin.end();
		}
	});
}

export async function tracePythonFile(
	filePath: string,
	stdinInput = ''
): Promise<TraceResult> {
	const code = existsSync(filePath) ? readFileSync(filePath, 'utf8') : '';
	const fileName = basename(filePath);

	if (!existsSync(filePath)) {
		return {
			language: 'Python',
			supportsStdin: true,
			filePath,
			fileName,
			code: '',
			files: {},
			steps: [],
			truncated: false,
			error: `File not found: ${filePath}`,
		};
	}

	const tracerFile = join(tmpdir(), `codementor_tracer_${randomUUID()}.py`);
	writeFileSync(tracerFile, PYTHON_TRACER_SCRIPT, 'utf8');

	try {
		let lastError: unknown;
		for (const cmd of getPythonCandidates()) {
			try {
				const { stdout, stderr } = await runWithInterpreter(
					cmd,
					tracerFile,
					filePath,
					stdinInput
				);
				const startIdx = stdout.indexOf(TRACE_START);
				const endIdx = stdout.indexOf(TRACE_END);
				if (startIdx === -1 || endIdx === -1) {
					throw new Error(
						stderr.trim() || 'Tracer did not produce visualization data.'
					);
				}

				const jsonStr = stdout
					.slice(startIdx + TRACE_START.length, endIdx)
					.trim();
				const parsed = JSON.parse(jsonStr) as {
					steps?: TraceStep[];
					truncated?: boolean;
					error?: string | null;
				};

				return {
					language: 'Python',
					supportsStdin: true,
					filePath,
					fileName,
					code,
					files: { [filePath]: code },
					steps: parsed.steps ?? [],
					truncated: parsed.truncated === true,
					error: parsed.error ?? undefined,
				};
			} catch (err) {
				lastError = err;
				if ((err as NodeJS.ErrnoException).code === 'ENOENT') {
					continue;
				}
				break;
			}
		}

		return {
			language: 'Python',
			supportsStdin: true,
			filePath,
			fileName,
			code,
			files: { [filePath]: code },
			steps: [],
			truncated: false,
			error: `Could not trace Python file: ${
				lastError instanceof Error ? lastError.message : String(lastError)
			}`,
		};
	} finally {
		try {
			unlinkSync(tracerFile);
		} catch {
			// Ignore cleanup failures
		}
	}
}