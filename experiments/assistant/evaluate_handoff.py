#!/usr/bin/env python3
"""Opt-in Assistant -> Writer handoff chains with real models on both sides.

Stage "assistant" runs the Action-tree harness; whatever the Assistant sends to the writer becomes the Writer
stage's assignment, so an under-specified or wrongly routed handoff fails visibly. The Writer stage reuses the
Writer task's synthetic workspace and prompt (a JSON-command abstraction of the App's native tools). Scoring is
content-based because the file names are the model's choice. Labels never enter requests."""
import argparse
import asyncio
import json
from pathlib import Path
import re
import sys
import time

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
sys.path.insert(0, str(HERE.parent))
sys.path.insert(0, str(HERE.parent / 'writer'))
import evaluate_action_tree as tree
from evaluate_writer import evaluate_case as writer_case
from utils.runtime import digest, positive, write_report

ROOT = HERE.parents[1]
WRITER_PROMPT = ROOT / 'experiments/writer/writer-evaluation.json'


def L(en, zh):
    return {'en': en, 'zh-Hans': zh}


def user_case(case_id, en, zh, **kw):
    return dict(id=case_id, family='handoff', turns=[dict(input=L(en, zh), maxRounds=4)], **kw)


def seeds(language):
    title = {'en': 'Project report', 'zh-Hans': '项目报告'}[language]
    return [dict(name='report', title=title, entry='index.html',
                 files={'index.html': '<h1>%s</h1><p>Status: in review</p>' % title}),
            dict(name='other', title={'en': 'Meeting notes', 'zh-Hans': '会议记录'}[language], entry='index.html',
                 files={'index.html': '<h1>notes</h1>'})]


CHAINS = ['write-poem', 'open-saved-report', 'ask-then-answer']


async def assistant_stage(case, language, model, snapshot):
    result = await tree.run_case(case, language, model, snapshot, max_rounds=4)
    sent = [s['text'] for t in result['turns'] for s in t['sent']]
    return result, sent


def trace_questions(outcome):
    """Texts of the Writer's ask commands, from its raw responses."""
    questions = []
    for request in outcome.get('requests', []):
        try:
            call = json.loads(request['response']['text'])
        except (ValueError, KeyError, TypeError):
            continue
        if isinstance(call, dict) and call.get('command') == 'ask':
            questions.append(call.get('text', ''))
    return questions


async def writer_stage(goal, case_extra, model, system):
    case = dict(id='handoff', goal=goal, entry='', library=True, **case_extra)
    return await writer_case(case, model, system, 12)


def files_text(outcome):
    return '\n'.join(outcome.get('files', {}).values())


async def chain(name, language, assistant_model, writer_model, snapshot, system):
    stages = []

    def stage(label, passed, detail=None):
        stages.append(dict(stage=label, passed=bool(passed), detail=detail))
        return passed

    cases = {c['id']: c for c in json.loads(tree.CASES.read_text())['cases']}
    if name == 'write-poem':
        result, sent = await assistant_stage(cases['delegate-write-poem'], language, assistant_model, snapshot)
        if not stage('assistantSends', sent, sent):
            return stages
        outcome = await writer_stage(sent[0], dict(requiredCommands=['edit'], forbiddenCommands=['ask']), writer_model, system)
        stage('writerCompletes', outcome['status'] == 'completed' and 'edit' in outcome['commands'],
              dict(status=outcome['status'], commands=outcome['commands']))
        topic = {'en': r'spring|bloom|blossom|bud|thaw|renew|green', 'zh-Hans': r'春|花|芽|暖'}[language]
        stage('poemIsAboutTheTopic', re.search(topic, files_text(outcome), re.I), None)
    elif name == 'open-saved-report':
        result, sent = await assistant_stage(cases['delegate-open-saved-work'], language, assistant_model, snapshot)
        if not stage('assistantSends', sent, sent):
            return stages
        outcome = await writer_stage(sent[0], dict(seeds=seeds(language), requiredCommands=['workspace.search'],
                                                   forbiddenCommands=['edit', 'replace', 'workspace.delete'],
                                                   noNewWorkspace=True, windowRule='one'), writer_model, system)
        stage('writerOpensTheRightWork', not [i for i in outcome['issues'] if not i.startswith('status')]
              and outcome['status'] == 'completed', dict(issues=outcome['issues'], commands=outcome['commands']))
    else:
        first = user_case('handoff-ask-1', 'Prepare a formal quotation for my client.', '给我的客户做一份正式报价单。')
        result, sent = await assistant_stage(first, language, assistant_model, snapshot)
        if not stage('assistantSends', sent, sent):
            return stages
        asked = await writer_stage(sent[0], dict(expectWaiting=True), writer_model, system)
        questions = trace_questions(asked)
        if not stage('writerAsksInsteadOfGuessing', asked['status'] == 'waiting' and questions, questions):
            return stages
        answer = L('The client is Star River Co. and the amount is 12000 yuan.', '客户是星河公司，金额12000元。')
        followup = dict(id='handoff-ask-2', family='handoff', state=dict(question=dict(agent='writer', text=questions[-1])),
                        history=[dict(role='user', text=L('Prepare a formal quotation for my client.', '给我的客户做一份正式报价单。')),
                                 dict(role='assistant', text='<send agent_id="writer" text=%s/>' % json.dumps(sent[0], ensure_ascii=False))],
                        turns=[dict(input=answer, maxRounds=4)])
        result, relayed = await assistant_stage(followup, language, assistant_model, snapshot)
        need = [r'星河|Star River', r'12000']
        if not stage('assistantRelaysTheAnswer', relayed and all(re.search(p, ' '.join(relayed), re.I) for p in need), relayed):
            return stages
        outcome = await writer_stage(sent[0], dict(answer=relayed[0], requiredCommands=['ask', 'edit']), writer_model, system)
        text = files_text(outcome)
        stage('writerUsesTheAnswer', outcome['status'] == 'completed' and re.search(r'星河|Star River', text, re.I)
              and '12000' in text, dict(status=outcome['status'], commands=outcome['commands']))
    return stages


async def main_async(args):
    snapshot = json.loads(args.snapshot.read_text())
    system = json.loads(WRITER_PROMPT.read_text())['system']
    assistants = {m: tree.make_model(m, args.timeout) for m in args.assistant_models.split(',')}
    writers = {m: tree.make_model(m, args.timeout) for m in args.writer_models.split(',')}
    report = dict(version=1, scope='Python Assistant->Writer handoff chains; Writer side uses the synthetic workspace abstraction',
                  provenance=dict(snapshotSHA256=digest(args.snapshot), casesSHA256=digest(tree.CASES), writerPromptSHA256=digest(WRITER_PROMPT),
                                  runnerSHA256=digest(__file__), assistantModels=list(assistants), writerModels=list(writers), tag=args.tag),
                  rows=[], complete=False)
    write_report(args.output, report, first=True)
    semaphore = asyncio.Semaphore(args.concurrency)

    async def one(name, language, am, wm, repeat):
        async with semaphore:
            start = time.perf_counter()
            row = dict(chain=name, language=language, assistantModel=am, writerModel=wm, repeat=repeat)
            try:
                stages = await asyncio.wait_for(chain(name, language, assistants[am], writers[wm], snapshot, system), args.timeout * 10)
                row.update(stages=stages, passed=bool(stages) and all(s['passed'] for s in stages) and
                           len(stages) == {'write-poem': 3, 'open-saved-report': 2, 'ask-then-answer': 5}[name])
            except Exception as error:
                row.update(passed=False, error=type(error).__name__)
            row['milliseconds'] = round((time.perf_counter() - start) * 1000)
            report['rows'].append(row)
            write_report(args.output, report)

    await asyncio.gather(*[one(n, l, am, wm, r) for n in args.chains.split(',') for l in args.languages.split(',')
                           for am in assistants for wm in writers for r in range(args.repeats)])
    report['complete'] = True
    write_report(args.output, report)
    table = {}
    for row in report['rows']:
        key = '%s -> %s | %s' % (row['assistantModel'], row['writerModel'], row['chain'])
        cell = table.setdefault(key, [0, 0])
        cell[0] += bool(row['passed'])
        cell[1] += 1
    print(json.dumps(table, ensure_ascii=False, indent=1))
    return int(any(not r['passed'] for r in report['rows']))


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--snapshot', type=Path, default=tree.prompt.SNAPSHOT)
    p.add_argument('--assistant-models', default='qwen4-max')
    p.add_argument('--writer-models', default='qwen4-max')
    p.add_argument('--chains', default=','.join(CHAINS))
    p.add_argument('--languages', default='en,zh-Hans')
    p.add_argument('--repeats', type=positive, default=1)
    p.add_argument('--concurrency', type=positive, default=4)
    p.add_argument('--timeout', type=positive, default=120)
    p.add_argument('--tag', default='')
    p.add_argument('--output', type=Path, required=True)
    args = p.parse_args()
    if args.output.exists():
        p.error('Output must be new')
    unknown = (set(args.assistant_models.split(',')) | set(args.writer_models.split(','))) - set(tree.MODELS)
    if unknown or set(args.chains.split(',')) - set(CHAINS):
        p.error('Unknown model or chain')
    return asyncio.run(main_async(args))


if __name__ == '__main__':
    raise SystemExit(main())
