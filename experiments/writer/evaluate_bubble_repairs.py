"""Paired synthetic editor-tool evaluation with reference Vim and deterministic Chromium gameplay."""

import argparse
import asyncio
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from utils.runtime import CloudChat, digest, run_cases

DATA = Path(__file__).parent / "datasets/bubble-repairs.json"
PROMPT = """You maintain a bubble game in an isolated workspace. Use one JSON tool object per response.
read(path,line?,count?) reads numbered source. openBuffer(path) selects a file. keys(keys) uses Normal-mode Vim keys,
ex(command) runs a Vim substitution, insert(line,text) inserts literal lines before line in the current file.
All keys calls must finish in Normal mode. For single-line replacement use nGccTEXT<Esc> or an ex substitution.
render checks the page, finish ends the task. Read before editing. File names: index.html, style.css, game.js.
Initially game.js is active. Example tool object: {"tool":"read","path":"game.js"}. Inspect the render before finish."""
LITERAL = """ For a local change prefer replace(path,reference,oldText,newText), with the returned read reference
and the shortest unique literal in the range. Only JSON string escaping applies."""
VIM_SCRIPT = r"""
set nomodeline noexrc noswapfile nobackup noundofile
let a = json_decode(join(readfile('args'), "\n"))
call cursor(a.line,a.col)
let v:errmsg = ''
try
 if a.tool ==# 'keys'
   call feedkeys(a.value,'nxt')
 else
   execute a.value
 endif
 if !empty(v:errmsg) | throw v:errmsg | endif
 call writefile([json_encode([line('.'),col('.')])], 'cursor')
 silent write! result
catch
 call writefile([v:exception], 'error')
endtry
qa!
"""


def reference_edit(source, cursor, tool, value):
    """Execute a single-buffer profile inside a macOS filesystem and network sandbox."""
    if tool == "ex" and not re.match(r"^(?:%|[0-9,$.]+)?s[^a-zA-Z0-9]", value):
        raise ValueError("Only substitutions are enabled in this Ex profile")
    if tool == "keys":
        if re.search(r"(?:cc|[iIoOaAcC])$", value) and "<Esc>" not in value:
            raise ValueError("Incomplete command: end insertion with <Esc>")
        for key, char in [("<Esc>", "\x1b"), ("<CR>", "\r"), ("<Tab>", "\t"), ("<BS>", "\x08")]:
            value = value.replace(key, char)
    with tempfile.TemporaryDirectory() as root:
        directory = Path(root).resolve()
        (directory / "source").write_text(source)
        (directory / "run.vim").write_text(VIM_SCRIPT)
        (directory / "args").write_text(
            json.dumps(dict(tool=tool, value=value, line=cursor[0], col=cursor[1]))
        )
        profile = f"""(version 1)(deny default)(import "system.sb")(allow process-exec (literal "/usr/bin/vim"))
        (allow file-map-executable)(allow sysctl-read)(allow mach-lookup)(allow file-read-metadata)
        (allow file-read* (subpath "/usr")(subpath "/System")(subpath "/Library/Apple")(literal "/dev/null")(subpath "{directory}"))
        (allow file-write* (subpath "{directory}")(literal "/dev/null"))"""
        proc = subprocess.run(
            [
                "/usr/bin/sandbox-exec",
                "-p",
                profile,
                "/usr/bin/vim",
                "-Z",
                "-Nu",
                "NONE",
                "-i",
                "NONE",
                "-n",
                "-es",
                "source",
                "-S",
                "run.vim",
            ],
            cwd=directory,
            env={"HOME": str(directory), "PATH": "/usr/bin", "LANG": "en_US.UTF-8"},
            timeout=4,
            capture_output=True,
        )
        if (directory / "error").exists():
            raise ValueError((directory / "error").read_text()[:300])
        if proc.returncode or not (directory / "result").exists():
            raise ValueError("Reference Vim did not complete the command")
        return (directory / "result").read_text(), json.loads((directory / "cursor").read_text())


async def gameplay(files, case):
    from playwright.async_api import async_playwright

    with tempfile.TemporaryDirectory() as root:
        for path, value in files.items():
            (Path(root) / path).write_text(value)
        async with async_playwright() as play:
            browser = await play.chromium.launch(channel=os.getenv("WRITER_CHROMIUM_CHANNEL", "chrome"))
            try:
                page = await browser.new_page(viewport={"width": 390, "height": 844})
                errors = []
                page.on("pageerror", lambda e: errors.append(str(e)))
                await page.route(re.compile("^https?://"), lambda route: route.abort())
                await page.add_init_script(
                    """let seed=91;Math.random=()=>((seed=seed*16807%2147483647)/2147483647);
                    window.setInterval=fn=>{window.testTick=fn;return 1}"""
                )
                await page.goto((Path(root) / "index.html").as_uri())
                await page.locator("#start").click(timeout=3000)
                facts = await page.evaluate(
                    """kind => {
                  const bubbles=()=>Array.from(document.querySelectorAll('.bubble')), step=()=>window.testTick();
                  const rect=()=>bubbles()[0].getBoundingClientRect(), y=()=>rect().top;
                  if(kind==='layout'){
                    const bottom=rect().top-document.querySelector('#stage').getBoundingClientRect().top;
                    const initial=y();step();const rises=y()<initial;
                    for(let i=0;i<60;i++)step();
                    const xs=bubbles().map(b=>b.getBoundingClientRect().left);
                    const n=xs.length;bubbles()[0].click();
                    return {bottom,rises,spread:Math.max(...xs)-Math.min(...xs),clickRemoves:bubbles().length===n-1};
                  }
                  let before=y();step();const earlySpeed=before-y();
                  const countWindow=()=>{const seen=new Set();for(let i=0;i<60;i++){step();for(const b of bubbles()){seen.add(b);b.click()}}return seen.size};
                  const earlyCount=countWindow();for(let i=0;i<600;i++){step();for(const b of bubbles())b.click()}
                  for(let i=0;i<100&&!bubbles().length;i++)step();
                  before=y();step();const lateSpeed=before-y(),lateCount=countWindow();
                  document.querySelector('#start').click();
                  const stillMoving=()=>{const probe=document.createElement('button');probe.className='bubble';
                    probe.style.top='280px';document.querySelector('#stage').append(probe);step();
                    const moved=parseFloat(probe.style.top)<280;probe.remove();return moved};
                  let movingAtTen=false;
                  for(let i=1;i<=11;i++){for(let t=0;t<100&&!bubbles().length;t++)step();
                    const [b,...others]=bubbles();if(!b)break;others.forEach(n=>n.click());b.style.top='-50px';step();
                    if(i===10){window.atTen=document.querySelector('#status').textContent;movingAtTen=stillMoving();}}
                  return {earlySpeed,lateSpeed,earlyCount,lateCount,movingAtTen,movingAtEleven:stillMoving(),atTen:window.atTen,atEleven:document.querySelector('#status').textContent};
                }""",
                    case,
                )
                passed = (
                    facts["bottom"] > 350
                    and facts["rises"]
                    and facts["spread"] > 30
                    and facts["clickRemoves"]
                    if case == "layout"
                    else facts["lateSpeed"] > facts["earlySpeed"] > 0
                    and facts["lateCount"] > facts["earlyCount"]
                    and facts["movingAtTen"]
                    and not facts["movingAtEleven"]
                    and "游戏结束" in facts["atEleven"]
                )
                return dict(passed=passed and not errors, facts=facts, errors=errors)
            finally:
                await browser.close()


async def evaluate(case, data, model, budget):
    files = {"index.html": data["html"], "style.css": data["css"], "game.js": data["js"]}
    for before, after in case.get("substitutions", []):
        files["game.js"] = files["game.js"].replace(before, after)
    active = "game.js"
    cursor = [1, 1]
    reads = {}
    trace = []
    first = None
    edits = failures = 0
    finished = False
    verified = None
    literal = case["variant"] == "replace"
    messages = [
        dict(role="system", content=PROMPT + (LITERAL if literal else "")),
        dict(role="user", content=case["goal"]),
    ]
    for _ in range(budget):
        response = await model.chat(messages)
        text = response["text"]
        messages.append(dict(role="assistant", content=text))
        edit = False
        call = {}
        try:
            call = json.loads(text)
            tool = call["tool"]
            path = call.get("path", active)
            if path not in files:
                raise ValueError("Missing file")
            if tool == "read":
                lines = files[path].splitlines(keepends=True)
                start = int(call.get("line", 1)) - 1
                count = int(call.get("count", 200))
                if not 0 <= start < len(lines) or not 1 <= count <= 200:
                    raise ValueError("Invalid range")
                ref = f"read_{len(trace)}"
                lo = len("".join(lines[:start]))
                src = "".join(lines[start : start + count])
                reads[ref] = (path, files[path], lo, lo + len(src))
                result = dict(
                    reference=ref,
                    text="".join(f"{i+1}\t{l}" for i, l in enumerate(lines[start : start + count], start)),
                )
            elif tool == "openBuffer":
                active = path
                cursor = [1, 1]
                result = dict(path=path)
            elif tool in ("keys", "ex", "replace", "insert"):
                edit = True
                target = path if tool == "replace" else active
                source = files[target]
                if tool == "replace":
                    if not literal:
                        raise ValueError("Unknown tool")
                    p, rev, lo, hi = reads[call["reference"]]
                    old = call["oldText"]
                    block = source[lo:hi]
                    a = block.find(old)
                    if p != path or rev != source:
                        raise ValueError("staleReference")
                    if not old or a < 0:
                        raise ValueError("notFound")
                    if block.find(old, a + 1) >= 0:
                        raise ValueError("ambiguousMatch")
                    updated = source[: lo + a] + call["newText"] + source[lo + a + len(old) :]
                elif tool == "insert":
                    lines = source.splitlines(keepends=True)
                    i = int(call["line"]) - 1
                    if not 0 <= i <= len(lines):
                        raise ValueError("Invalid line")
                    lines.insert(i, call["text"] + "\n")
                    updated = "".join(lines)
                else:
                    updated, cursor = reference_edit(
                        source, cursor, tool, call["keys" if tool == "keys" else "command"]
                    )
                changed = source != updated
                files[target] = updated
                edits += int(changed)
                if changed:
                    verified = None
                if first is None:
                    first = changed
                result = dict(changed=changed)
            elif tool == "render":
                verified = await gameplay(files, case["caseID"])
                result = dict(errors=verified["errors"])
            elif tool == "finish":
                finished = True
                result = dict(finished=True)
            else:
                raise ValueError("Unknown tool")
        except Exception as error:
            failures += 1
            result = dict(error=str(error)[:350])
            if edit and first is None:
                first = False
        trace.append(dict(response=response, result=result))
        messages.append(dict(role="user", content=json.dumps(result, ensure_ascii=False)))
        if finished:
            break
    checks = await gameplay(files, case["caseID"])
    return dict(
        passed=bool(finished and verified and checks["passed"]),
        firstEditSucceeded=first,
        failedCalls=failures,
        changedEdits=edits,
        requests=len(trace),
        finished=finished,
        behavior=checks,
        trace=trace,
        files=files,
    )


async def main(args):
    if args.rescore:
        raw = json.loads(args.rescore.read_text())
        if not raw["complete"]:
            raise ValueError("Input report is incomplete")

        async def rescore(row):
            behavior = await gameplay(row["files"], row["id"].split("-")[0])
            rendered = False
            for step in row["trace"]:
                if step["result"].get("changed"):
                    rendered = False
                if "errors" in step["result"]:
                    rendered = True
            return dict(
                passed=bool(row["finished"] and rendered and behavior["passed"]),
                behavior=behavior,
                requests=row["requests"],
                firstEditSucceeded=row["firstEditSucceeded"],
                failedCalls=row["failedCalls"],
            )

        return await run_cases(
            raw["rows"],
            rescore,
            args.output,
            timeout=60,
            provenance=dict(
                source=args.rescore.name, sourceSHA256=digest(args.rescore), scorerSHA256=digest(__file__)
            ),
        )
    if not args.config:
        raise ValueError("--config is required to run the model")
    data = json.loads(DATA.read_text())
    config = json.loads(args.config.read_text())
    model = CloudChat(config, timeout=90)
    cases = [
        dict(c, id=c["id"] + "-" + v, caseID=c["id"], variant=v)
        for c in data["cases"]
        for v in ("prompt", "replace")
    ]
    return await run_cases(
        cases,
        lambda c: evaluate(c, data, model, args.budget),
        args.output,
        timeout=420,
        provenance=dict(
            dataset=digest(DATA),
            runner=digest(__file__),
            config=digest(args.config),
            model=config["model"],
            budget=args.budget,
            scope="Synthetic tool protocol, restricted reference Vim, Chromium",
        ),
    )


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--config", type=Path)
    parser.add_argument("--rescore", type=Path)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--budget", type=int, default=14)
    raise SystemExit(asyncio.run(main(parser.parse_args())))
