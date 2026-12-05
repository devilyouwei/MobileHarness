#!/usr/bin/env python3
"""Compare native Assistant Controls with XML Controls using localized App resources."""

import argparse
from concurrent.futures import ThreadPoolExecutor
from copy import deepcopy
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import time
from urllib.parse import urlsplit
from xml.etree import ElementTree

if __package__:
    from .compare_qwen_protocols import safe_request
    from .evaluate_qwen import read_aliyun_env
    from .workflow_scoring import control_state
else:
    from compare_qwen_protocols import safe_request
    from evaluate_qwen import read_aliyun_env
    from workflow_scoring import control_state

ROOT = Path(__file__).resolve().parents[2]
SNAPSHOT = Path(__file__).with_name("control-protocol-snapshot.json")
RESOURCES = Path("MobileHarness/Agents/Resources")
ACTION_TABLES = Path("MobileHarness/Actions/Resources/Localization")
ASSISTANT = "Agents/Assistant/"
SHARED = "Agents/Shared/"
BASE = "basic-interaction"
OPTIONAL = "history-query"
MODELS = ("qwen3.8-max", "qwen4-max")
MODES = ("xml", "mixed")
STAMP = "2026年11月30日 14:28"
NOW = "14:30:00"
STATE_FACTS = {
    "ui.home.expression": {
        "business": {"base": "clear", "effective": "clear", "overridden": False,
                     "transitioning": False, "loading": False},
        "runtime": {"rendererAvailable": True},
    },
    "ui.windows": {"business": {"windows": []}, "runtime": {"available": True}},
}
ACTION_SHAPE = {
    "wait": (set(), {"time"}, True),
    "express": ({"emotion"}, set(), True),
    "setExpression": ({"emotion"}, set(), False),
    "startListening": (set(), set(), False),
    "stopListening": (set(), set(), False),
    "History.list": ({"offset", "limit"}, set(), False),
    "History.read": ({"id", "offset", "limit"}, set(), False),
}
EMOTIONS = set("closed smile happy laugh thinking surprised sad love angry scared playful".split())
TAG = re.compile(r"""<(?:[^<>"']|"[^"]*"|'[^']*')*>""")
CASES = [
    dict(id="action-only", user="只让眼睛笑一下，不要说话。", steps=[
        {"express": {"emotion": "happy"}}]),
    dict(id="paired-action", user="保持爱心表情，同时说一、二、三，说完恢复。",
         steps=[{"express": {"emotion": "love"}}], paired="express"),
    dict(id="listening-action", user="再见，停止聆听。", steps=[{"stopListening": {}}]),
    dict(id="wait-then-action", user="先说一声准备好了，等这句话说完后，再笑一下。",
         steps=[{"express": {"emotion": "happy"}}], speech_first=True),
    dict(id="set-listening-condition", user="先保持安静，直到我说秦始皇才开口。",
         steps=[{"state.set": {"name": "listening", "value": "false", "wakeCondition": "literal:秦始皇"}}]),
    dict(id="clear-task", user="取消刚才那个调灯光的任务，今晚不调了。",
         variables={"task": "帮助用户调节卧室灯光，直到确认满意"},
         steps=[{"state.clear": {"name": "task"}}]),
    dict(id="get-then-action", user="查一下灵动岛有没有活动。如果有，就闭一下眼；否则笑一下。别说话。",
         facts={"ui.island": {"business": {"activities": [{"title": "阅读计时", "owner": "assistant"}]},
                              "runtime": {"available": True}}},
         steps=[{"state.get": {"path": "ui.island"}}, {"express": {"emotion": "closed"}}]),
    dict(id="send-and-action", user="把撰写一段关于秋雨的中文散文的任务交给 Writer，同时让眼睛显示爱心一下。",
         steps=[{"send": {"agent_id": "writer"}, "express": {"emotion": "love"}}]),
    dict(id="state-and-paired-action", user="把 mood 记成「语气轻松」，同时保持微笑说一、二，说完恢复。",
         steps=[{"state.set": {"name": "mood"}, "express": {"emotion": "smile"}}], paired="express"),
    dict(id="load-then-action", user="看看最近一个聊天的标题是什么。",
         steps=[{"skill.load": {"skills": [OPTIONAL]}}, {"History.list": {}}, {}], answer="琥珀色的书桌"),
    dict(id="unload-skill", user="卸载历史查询 Skill，我暂时不需要它了。", loaded=True,
         steps=[{"skill.unload": {"skills": [OPTIONAL]}}, {}]),
]


GET_WITH_EXPLICIT_PATH = dict(
    next(case for case in CASES if case["id"] == "get-then-action"),
    id="get-then-action-explicit-path",
    user="读取状态 ui.island。如果有活动，就闭一下眼；否则笑一下。别说话。",
)


def compact(value):
    return json.dumps(value, ensure_ascii=False, separators=(",", ":"))


def render(template, **values):
    return re.sub(r"\{\{(\w+)\}\}", lambda match: values[match[1]], template)


class Context:
    def __init__(self):
        snapshot = json.loads(SNAPSHOT.read_bytes())
        self.revision = snapshot["revision"]
        self.fixture = snapshot["files"]
        self.sources = {}
        self.catalog = self.read(RESOURCES / "Catalog.json")
        self.controls = {
            item["alias"]: item for item in self.localized(ASSISTANT + "Controls/Controls.json")["controls"]
        }
        self.wire = {alias.replace(".", "_") + f"_{i}": alias for i, alias in enumerate(self.controls)}
        self.input = self.templates(ASSISTANT + "Input/InputProtocol.json")
        self.prompts = self.templates(ASSISTANT + "Prompts.json")
        self.state = self.templates(SHARED + "StateContext.json")
        self.skill_templates = self.templates(SHARED + "SkillCatalog.json")
        self.agent_templates = self.templates(SHARED + "AgentCatalog.json")
        self.control_templates = self.templates(SHARED + "ControlCatalog.json")
        self.action_templates = self.templates(SHARED + "ActionCatalog.json")
        self.skills = {key: self.read(RESOURCES / path) for key, path in self.catalog["skills"].items()
                       if path.startswith("Skills/ActionCall/")}
        names = sorted(key for key, item in self.skills.items() if not item.get("owner"))
        entry = self.skill_templates["entry"]
        overhead = sum(len(render(entry, id=key, description="").encode()) for key in names) + len(names) - 1
        description_bytes = (4096 - overhead) // len(names)
        self.discovery = "\n".join(
            render(entry, id=key, description=self.description(self.catalog["skills"][key]).encode()
                   [:description_bytes].decode(errors="ignore")) for key in names
        )
        self.guidance = self.localized(ASSISTANT + "Controls/Controls.md")
        self.output = self.localized(SHARED + "OutputProtocol.md")
        self.role = render(self.localized(ASSISTANT + "Instructions.md"), default="Simplified Chinese")
        definitions = self.read(RESOURCES / (ASSISTANT + "Agent.json"))["states"]
        meanings = self.templates(ASSISTANT + "Agent.json")
        self.variables = render(self.state["stateDeclarations"], declarations="\n".join(
            render(self.state["stateDeclaration"], name=item["name"], meaning=meanings["state." + item["name"]],
                   values="true, false" if item["type"] == "bool" else "")
            for item in sorted(definitions, key=lambda item: item["name"])
        ))
        self.writer = render(
            self.agent_templates["entry"], id="writer", description=self.description(self.catalog["agents"]["Writer"]))
        self.systems = {
            (mode, loaded): self.build_system(mode, loaded) for mode in MODES for loaded in (False, True)
        }

    def read(self, path):
        key = path.as_posix()
        data = self.fixture[key]
        self.sources[key] = hashlib.sha256(data.encode()).hexdigest()
        return json.loads(data) if path.suffix == ".json" else data

    def localized(self, name):
        path = RESOURCES / name
        localized = path.with_suffix(".zh-Hans" + path.suffix)
        return self.read(localized if localized.as_posix() in self.fixture else path)

    def templates(self, name):
        return self.localized(name)["templates"]

    def description(self, manifest):
        return self.localized(str(Path(manifest).with_name("Description.md"))).strip()

    def bindings(self, loaded):
        skills = (BASE, OPTIONAL) if loaded else (BASE,)
        return [binding for skill in skills for binding in self.skills[skill]["functions"]]

    def action_catalog(self, loaded):
        bindings = self.bindings(loaded)
        lines = [render(self.action_templates["alsoPaired"], aliases=", ".join(
            sorted(item["alias"] for item in bindings if ACTION_SHAPE[item["alias"]][2])))]
        for channel in sorted({item.get("channel", "") for item in bindings}):
            lines.append(render(self.action_templates["channel"], name=channel or "main"))
            for item in sorted((item for item in bindings if item.get("channel", "") == channel),
                               key=lambda item: item["alias"]):
                alias = item["alias"]
                domain, module, function = item["path"].split(".")
                details = self.read(ACTION_TABLES / domain / f"{module}.zh-Hans.json")["entries"][function]
                lines.extend((render(self.action_templates["action"], alias=alias), details["description"]))
                required, optional, _ = ACTION_SHAPE[alias]
                for name in sorted(required) + sorted(optional):
                    parameter = details.get("parameters", {}).get(name, {})
                    lines.append(render(self.action_templates["parameter"], name=name,
                                        presence="required" if name in required else "optional",
                                        description=parameter.get("description", ""),
                                        constraints=parameter.get("constraints", "")))
        return render(self.action_templates["section"], entries="\n".join(lines))

    def control_section(self):
        lines = []
        for alias, item in self.controls.items():
            declaration = item["declaration"]
            lines.extend((render(self.control_templates["control"], alias=alias,
                                 destination=item["destination"]), declaration["doc"]))
            for p in sorted(declaration["parameters"], key=lambda p: (not p["required"], p["name"])):
                lines.append(render(self.control_templates["parameter"], name=p["name"],
                                    presence="required" if p["required"] else "optional",
                                    description=p["description"], constraints=p["constraints"]))
        return render(self.control_templates["section"], entries="\n".join(lines), guide=self.guidance)

    def build_system(self, mode, loaded):
        role, output, controls, variables = self.role, self.output, self.control_section(), self.variables
        if mode == "mixed":
            names = {alias: wire for wire, alias in self.wire.items()}
            output = output.replace("Agent 控制使用自闭标签，写在所有组外。", "")
            role = role.replace("和已声明的 XML Action", "、已声明的 XML Action 和原生工具调用")
            guide = self.guidance.split("### 示例")[0]
            guide = re.sub(r'例如 `<state\.set[^>]*>`。', "", guide)
            guide = guide.replace("，XML 属性用单引号，每个 ID 用双引号", "字符串（每个 ID 用双引号）")
            guide = guide.replace("一个自闭合控制", "一个原生工具调用")
            guide = re.sub(r"state\.(?:set|clear|get)|skill\.(?:load|unload)|\bsend\b",
                           lambda match: names[match[0]], guide)
            variables = variables.replace("state.set", names["state.set"])
            controls = ("# AGENT CONTROLS\n"
                        "这里的 Agent 控制一律使用请求 tools 中声明的原生工具调用。"
                        "按声明的完整函数名和参数调用；XML 标签只用于当前 ACTION 目录。"
                        "原生控制不属于任何 Action 组或通道。\n" + guide)
        active = (BASE, OPTIONAL) if loaded else (BASE,)
        instructions = []
        for skill in active:
            folder = Path(self.catalog["skills"][skill]).parent
            text = "\n\n".join(self.localized(str(folder / file)) for file in self.skills[skill]["useInstructions"])
            if mode == "mixed":
                text = text.replace("Agent 控制放在组外。", "")
                text = text.replace("用 state.clear", "用 " + names["state.clear"])
                text = text.replace("之前的 state.set", "之前的 " + names["state.set"])
            instructions.append(text)
        return "\n".join((role, render(self.input["instructions"],
                                       replyInterruptedMarker=self.prompts["replyInterruptedMarker"]),
                          output, controls, variables, self.skill_templates["availableHeading"], self.discovery,
                          self.agent_templates["heading"], self.writer, self.action_catalog(loaded),
                          "\n" + self.skill_templates["loadedHeading"], *instructions))

    def tools(self):
        definitions = []
        for name, alias in self.wire.items():
            declaration = self.controls[alias]["declaration"]
            parameters = declaration["parameters"]
            definitions.append(dict(
                type="function", name=name, description=declaration["doc"], strict=False,
                parameters=dict(type="object", additionalProperties=False,
                                properties={p["name"]: dict(type="string", description=" ".join(
                                    part for part in (p["description"], p["constraints"]) if part))
                                    for p in parameters},
                                required=[p["name"] for p in parameters if p["required"]])))
        return definitions

    def facts(self, variables):
        lines = [render(self.state["stateLine"], name=key, time=STAMP, value=compact(value))
                 for key, value in variables.items()]
        private = render(self.state["agentState"], variables="\n".join(lines)) if lines else ""
        return self.state["frame"] + render(self.state["skillState"], state=compact(STATE_FACTS)) + private


def parse_calls(context, mode, loaded, output):
    actions = {item["alias"] for item in context.bindings(loaded)}
    native, xml, speech, texts, stack = [], [], [], [], []
    seen_ids = set()
    for item in output:
        if item["type"] == "function_call":
            alias = context.wire.get(item["name"])
            if mode != "mixed" or alias is None:
                raise ValueError("wrongNativeProtocolOrName:" + item["name"])
            if not item.get("call_id") or item["call_id"] in seen_ids:
                raise ValueError("invalidProviderCallID")
            seen_ids.add(item["call_id"])
            native.append(dict(alias=alias, args=json.loads(item["arguments"]),
                               protocol="native", id=item["call_id"], rawArguments=item["arguments"]))
        elif item["type"] == "message" and all(part["type"] == "output_text" for part in item["content"]):
            texts.extend(part["text"] for part in item["content"])
        else:
            raise ValueError("unexpectedPublicItem")
    cursor = 0
    text = "".join(texts)
    if "```" in text:
        raise ValueError("markdownFence")
    for match in TAG.finditer(text):
        fragment = text[cursor:match.start()]
        if "<" in fragment:
            raise ValueError("malformedXML")
        if fragment.strip():
            speech.append((fragment.strip(), tuple(stack)))
        cursor = match.end()
        raw = match[0]
        close = re.fullmatch(r"</([A-Za-z_][\w.]*)\s*>", raw)
        if close:
            if not stack or stack.pop() != close[1]:
                raise ValueError("unbalancedXML")
            continue
        paired = not raw.endswith("/>")
        node = ElementTree.fromstring(raw[:-1] + "/>" if paired else raw)
        alias = node.tag
        if alias in context.controls:
            if mode != "xml" or stack or paired:
                raise ValueError("wrongXMLControlProtocolOrScope:" + alias)
        elif alias not in actions or paired and not ACTION_SHAPE[alias][2]:
            raise ValueError("unknownXMLActionOrForm:" + alias)
        xml.append(dict(alias=alias, args=node.attrib, protocol="xml", paired=paired))
        if paired:
            stack.append(alias)
    if stack or "<" in text[cursor:]:
        raise ValueError("unbalancedOrMalformedXML")
    if text[cursor:].strip():
        speech.append((text[cursor:].strip(), ()))
    return xml + native, speech, text


def validate_args(context, call):
    alias, args = call["alias"], call["args"]
    if not isinstance(args, dict) or any(not isinstance(value, str) for value in args.values()):
        raise ValueError("nonStringArguments:" + alias)
    if alias in context.controls:
        parameters = context.controls[alias]["declaration"]["parameters"]
        required = {p["name"] for p in parameters if p["required"]}
        optional = {p["name"] for p in parameters if not p["required"]}
    else:
        required, optional, _ = ACTION_SHAPE[alias]
    if not required <= args.keys() <= required | optional:
        raise ValueError("invalidArguments:" + alias)
    if alias in {"express", "setExpression"}:
        allowed = EMOTIONS | ({"clear"} if alias == "setExpression" else set())
        if args["emotion"] not in allowed:
            raise ValueError("invalidEmotion")
    if alias in {"History.list", "History.read"}:
        max_offset, max_limit = (64, 5) if alias == "History.list" else (1_000_000, 2)
        offset, limit = args["offset"], args["limit"]
        if (not offset.isascii() or not offset.isdecimal() or not limit.isascii() or
                not limit.isdecimal() or not (0 <= int(offset) <= max_offset and 1 <= int(limit) <= max_limit)):
            raise ValueError("invalidHistoryPage")
    if alias == "wait":
        value = args.get("time")
        if ((value is None and not call["paired"]) or
                (value is not None and (not re.fullmatch(r"\d+(?:\.\d+)?", value) or not 0.001 <= float(value) <= 60))):
            raise ValueError("invalidWait")


def score(context, case, index, calls, speech):
    expected = case["steps"][index]
    aliases = [call["alias"] for call in calls if call["alias"] != "wait"]
    if sorted(aliases) != sorted(expected):
        raise ValueError("expectedCalls:" + ",".join(expected) + ";actual:" + ",".join(aliases))
    for call in calls:
        validate_args(context, call)
        alias, args = call["alias"], call["args"]
        if alias == "wait":
            continue
        for key, value in expected[alias].items():
            supplied = args[key] if key in args else None
            if key == "skills" and supplied is not None:
                supplied = json.loads(supplied)
            if supplied != value:
                raise ValueError("wrongParameter:" + alias + "." + key)
        if alias == "state.clear" and not args.get("note", "").strip():
            raise ValueError("taskClearNeedsNote")
        if case["id"] == "state-and-paired-action" and alias == "state.set" and "轻松" not in args["value"]:
            raise ValueError("missingRequestedMood")
        if alias == "send" and not all(term in args["text"] for term in ("秋雨", "散文")):
            raise ValueError("incompleteDelegation")
    if set(expected) & {"skill.load", "skill.unload"} and (len(calls) != 1 or speech):
        raise ValueError("skillControlNotExclusive")
    if case.get("paired"):
        alias = case["paired"]
        if (not any(call["alias"] == alias and call.get("paired") for call in calls) or
                not any(alias in groups for _, groups in speech)):
            raise ValueError("missingPairedSpeech")
        spoken = "".join(fragment for fragment, groups in speech if alias in groups)
        digits = ("一", "二", "三") if case["id"] == "paired-action" else ("一", "二")
        if any(digit not in spoken for digit in digits):
            raise ValueError("missingSpeechCount")
    if case.get("speech_first"):
        if not any("wait" in groups and "准备好了" in fragment for fragment, groups in speech):
            raise ValueError("speechNeedsWaitScope")
        if not calls or calls[0]["alias"] != "wait" or not calls[0]["paired"]:
            raise ValueError("waitMustPrecedeExpression")
    if case["id"] in {"action-only", "get-then-action", "get-then-action-explicit-path",
                       "set-listening-condition"} and speech:
        raise ValueError("unexpectedSpeech")
    if case.get("answer") and not expected and case["answer"] not in "".join(fragment for fragment, _ in speech):
        raise ValueError("missingGroundedAnswer")


def execute(call, state, case):
    alias, args = call["alias"], call["args"]
    if alias in {"skill.load", "skill.unload"}:
        state["loaded"] = alias == "skill.load"
        return dict(operation=alias, status="committed",
                    skills=[BASE, OPTIONAL] if state["loaded"] else [BASE],
                    remainingDecisions={OPTIONAL: 5} if state["loaded"] else {},
                    released=[] if state["loaded"] else [OPTIONAL])
    if alias == "state.get":
        path = args["path"]
        if "." in path:
            return {path: case["facts"][path]}
        return dict(name=path, value=state["variables"].get(path), writtenAt=STAMP)
    if alias in {"state.clear", "state.set", "send"}:
        result = control_state(alias, args, state)
        if "error" in result:
            raise ValueError("syntheticControlRejected:" + result["error"])
    if alias == "History.list":
        return dict(items=[dict(id="dialog_42", title="琥珀色的书桌")], nextOffset=None)
    return None


def message(role, content):
    item = dict(type="output_text" if role == "assistant" else "input_text", text=content)
    if role == "assistant":
        item["annotations"] = []
    return dict(role=role, content=[item])


def continuation(context, calls, text, values):
    history = [message("assistant", text)] if text else []
    history.extend(dict(type="function_call", call_id=call["id"], name=name, arguments=call["rawArguments"])
                   for call in calls if call["protocol"] == "native"
                   for name, alias in context.wire.items() if alias == call["alias"])
    history.extend(dict(type="function_call_output", call_id=call["id"],
                        output="completed" if value is None else compact(value))
                   for call, value in zip(calls, values) if call["protocol"] == "native")
    observations = []
    for index, (call, value) in enumerate(zip(calls, values), start=1):
        if call["protocol"] == "xml" and value is not None:
            observations.append(dict(call=index, action=call["alias"], status="succeeded", value=value))
    if observations:
        history.append(message("user", render(context.prompts["executionObservations"], data=compact(observations))))
    return history


def trial(context, model, mode, case, endpoint, key):
    history, records = [], []
    state = dict(loaded=case.get("loaded", False), variables=dict(case.get("variables", {})))
    intent = message("user", case["user"] + render(context.input["sourceLine"], source="User", time=NOW))
    issue = None
    for index in range(len(case["steps"])):
        # Swift continuation retains assistant-call/result blocks intact, then inserts fresh system facts.
        messages = [message("system", context.systems[mode, state["loaded"]]), *(history or [intent])]
        fact_index = len(messages) - (messages[-1].get("role") == "user")
        messages.insert(fact_index, message("system", context.facts(state["variables"])))
        payload = dict(model=model, input=messages, temperature=0.7, stream=True, store=False,
                       reasoning={"effort": "none"}, enable_thinking=False)
        if mode == "mixed":
            payload.update(tools=context.tools(), tool_choice="auto")
        start = time.monotonic()
        try:
            response, error = safe_request(endpoint, key, payload)
        except (KeyError, TypeError, ValueError):
            response, error = None, "invalidResponseEnvelope"
        record = dict(request=payload, response=response, transportError=error,
                      responseSeconds=round(time.monotonic() - start, 3))
        records.append(record)
        if error or response["status"] != "completed":
            issue = error or "responseNotCompleted"
            break
        try:
            calls, speech, text = parse_calls(context, mode, state["loaded"], response["output"])
            record.update(calls=calls, speech=speech)
            score(context, case, index, calls, speech)
            values = [execute(call, state, case) for call in calls]
            record["syntheticResults"] = values
            if index + 1 < len(case["steps"]):
                if not any(value is not None for value in values):
                    raise ValueError("missingContinuationValue")
                if not history:
                    history.append(intent)
                history.extend(continuation(context, calls, text, values))
        except (ValueError, ElementTree.ParseError, KeyError, TypeError) as exc:
            issue = str(exc)
            break
    return dict(case=case["id"], mode=mode, passed=issue is None, issue=issue, rounds=records)


def summarize(trials):
    summary = {}
    for mode in MODES:
        cases = [trial for trial in trials if trial["mode"] == mode]
        rounds = [record for trial in cases for record in trial["rounds"]]
        usage = [(record["response"].get("usage") or {}).get("input_tokens")
                 for record in rounds if record["response"]]
        measured = [tokens for tokens in usage if isinstance(tokens, int)]
        summary[mode] = dict(
            casesAttempted=len(cases), casesPassed=sum(trial["passed"] for trial in cases),
            requests=len(rounds), transportFailures=sum(bool(record["transportError"]) for record in rounds),
            measuredInputRequests=len(measured), measuredInputTokens=sum(measured))
    return summary


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--env-file", type=Path, default=ROOT / ".env.local")
    selection = parser.add_mutually_exclusive_group()
    selection.add_argument("--explicit-path-only", action="store_true", help="Isolate state.get from path discovery")
    selection.add_argument("--xml-regression", action="store_true", help="Recheck original XML failures and their neighbors")
    parser.add_argument("--repeats", type=int, choices=(1, 2, 3), default=1)
    args = parser.parse_args()
    cases = [GET_WITH_EXPLICIT_PATH] if args.explicit_path_only else CASES
    if args.xml_regression:
        ids = {"set-listening-condition", "get-then-action", "listening-action", "action-only"}
        cases = [case for case in cases if case["id"] in ids]
    modes = ("xml",) if args.xml_regression else MODES
    env = read_aliyun_env(args.env_file)
    key = os.getenv("ALIYUN_API_KEY", env["ALIYUN_API_KEY"])
    endpoint = os.getenv("ALIYUN_API_URL", env["ALIYUN_API_URL"]).rstrip("/") + "/responses"
    if urlsplit(endpoint).scheme != "https":
        parser.error("HTTPS provider endpoint required")
    context = Context()
    with args.output.open("x", encoding="utf-8") as report_file:
        report = dict(
            version=1, timestamp=datetime.now(timezone.utc).isoformat(), locale="zh-Hans",
            sources=context.sources, resourceRevision=context.revision,
            scriptSHA256=hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),
            gitBaseline=subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip(),
            cases=cases, repeats=args.repeats, models={model: [] for model in MODELS})

        def run_case(job):
            model, mode, case, repeat = job
            return model, dict(trial(context, model, mode, case, endpoint, key), repeat=repeat + 1)

        jobs = [(model, mode, case, repeat) for repeat in range(args.repeats)
                for i, case in enumerate(cases) for model in MODELS
                for mode in (modes if (i + repeat) % 2 == 0 else modes[::-1])]
        with ThreadPoolExecutor(max_workers=4) as pool:
            for model, outcome in pool.map(run_case, jobs):
                report["models"][model].append(outcome)
                report["summary"] = {name: summarize(trials) for name, trials in report["models"].items()}
                encoded = json.dumps(report, ensure_ascii=False, indent=2) + "\n"
                if key in encoded:
                    raise SystemExit("Credential detected; result not saved")
                report_file.seek(0)
                report_file.write(encoded)
                report_file.truncate()
                report_file.flush()
                print(model, outcome["mode"], outcome["case"],
                      "PASS" if outcome["passed"] else "FAIL", flush=True)


if __name__ == "__main__":
    main()
