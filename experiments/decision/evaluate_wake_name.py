"""Measure a three-template wake-name matcher with the pinned Zipformer encoder.

The input manifest supplies independent enrollment, development and holdout WAVs.
A recording is tested as a stream. Only enrollment is trimmed to voiced audio.
"""

import argparse
import hashlib
import json
import math
import platform
from pathlib import Path

import numpy as np

if __package__:
    from .zipformer_coreml import RATE, SPEC_PATH, load_host, prepare_release
else:
    from zipformer_coreml import RATE, SPEC_PATH, load_host, prepare_release


class Encoder:
    def __init__(self, root, spec):
        self.host = load_host(root, spec)
        self.manifest = json.loads((root / "manifest.json").read_text())
        self.predict = self.host.CoreML(root, {"encoder": self.manifest["graphs"]["encoder"]}, "CPU_ONLY")

    def frames(self, audio):
        # The published host owns filterbank and cache initialization. No token decoding.
        stream = self.host.Stream(self.predict, self.manifest, {(1,): self.host.Keyword("unused", 1, 1)})
        stream.frontend.accept_waveform(RATE, audio.tolist())
        output = []
        while stream.frame + stream.window <= stream.frontend.num_frames_ready:
            features = np.stack([stream.frontend.get_frame(i) for i in
                                 range(stream.frame, stream.frame + stream.window)])[None]
            vectors, *cache = self.predict("encoder", (features, *stream.cache))
            output.extend(vectors[0])
            stream.cache = tuple(cache)
            stream.frontend.pop(stream.hop)
            stream.frame += stream.hop
        return np.array(output)


def scores(template, stream):
    """Subsequence DTW, with a bounded slope and a complete template at every hit."""
    cosine = np.clip(template @ stream.T, -1, 1)
    rows, cols = cosine.shape
    dp = np.full((rows + 1, cols + 1), np.inf)
    dp[0] = 0
    for i in range(1, rows + 1):
        cost = 1 - cosine[i - 1]
        dp[i, 1:] = dp[i - 1, :-1] + cost
        if i > 1:
            dp[i, 1:] = np.minimum(dp[i, 1:], dp[i - 2, :-1] + cost + 1 - cosine[i - 2])
        dp[i, 2:] = np.minimum(dp[i, 2:], dp[i - 1, :-2] + (cost[1:] + cost[:-1]) / 2)
    return 1 - dp[-1, 1:] / rows


def normalized(vectors):
    return vectors / np.maximum(1e-8, np.linalg.norm(vectors, axis=1, keepdims=True))


def extract(encoder, audio, enrollment):
    voiced = np.flatnonzero(abs(audio) > max(.003, .03 * np.max(abs(audio))))
    if not len(voiced):
        raise ValueError("No voiced audio")
    # Align encoder frames to the same 16 kHz stream origin. Flush lookahead only offline.
    padded = np.pad(audio, (0, RATE // 2))
    frames = normalized(encoder.frames(padded))
    if enrollment:
        frames = frames[voiced[0] // 640:math.ceil((voiced[-1] + 1) / 640)]
    return frames


def run(manifest):
    spec = json.loads(SPEC_PATH.read_text())
    encoder = Encoder(prepare_release(spec), spec)
    templates = {}
    cases = []
    failures = []
    for item in json.loads(manifest.read_text()):
        try:
            path = manifest.parent / item["wav"]
            pcm = encoder.host.read_pcm(path)
            group = item["group"]
            frames = extract(encoder, pcm, group == "enroll")
            if group == "enroll":
                templates.setdefault(item["name"], []).append(frames)
                continue
            reference = templates[item["name"]]
            if len(reference) != 3:
                raise ValueError("Expected three enrollment samples")
            trace = np.maximum.reduce([scores(t, frames) for t in reference])
            # Discard endpoint scores requiring padding beyond captured audio.
            ready_ms = (np.arange(len(trace)) // 4 * 160 + 295).astype(int)
            live = trace[ready_ms <= len(pcm) * 1000 / RATE]
            if not len(live):
                raise ValueError("No complete live encoder window")
            voiced_end_ms = None
            if item.get("phrase") == item["name"]:
                voiced_samples = np.flatnonzero(abs(pcm) > max(.003, .03 * np.max(abs(pcm))))
                voiced_end_ms = (int(voiced_samples[-1]) + 1) * 1000 / RATE
            cases.append(dict(
                item, sha256=hashlib.sha256(path.read_bytes()).hexdigest(),
                seconds=len(pcm) / RATE, peak=float(live.max()) if np.isfinite(live.max()) else None,
                scores=[float(x) if np.isfinite(x) else None for x in live], voicedEndMS=voiced_end_ms,
            ))
        except Exception as error:
            failures.append(dict(item, error=str(error)))
    def peak(case):
        return case["peak"] if case["peak"] is not None else -math.inf

    thresholds = {}
    for name in templates:
        negatives = [peak(c) for c in cases if c["name"] == name and c["group"] == "dev" and not c["positive"]]
        if negatives and math.isfinite(max(negatives)):
            thresholds[name] = float(np.nextafter(max(negatives), np.inf))
    # Pick one operating point for previously unseen names, using development cases only.
    development = [c for c in cases if c["group"] == "dev"]
    positive = [peak(c) for c in development if c["positive"]]
    negative = [peak(c) for c in development if not c["positive"]]
    def loss(t):
        misses = sum(p < t for p in positive) / len(positive)
        false = sum(n >= t for n in negative) / len(negative)
        return (misses + 2 * false, false, misses, -t)
    global_threshold = min((n / 100 for n in range(40, 100)), key=loss) if positive and negative else None
    for c in cases:
        c["detected"] = peak(c) >= global_threshold if global_threshold is not None else None
        crossing = next((i for i, value in enumerate(c["scores"])
                         if global_threshold is not None and value is not None and value >= global_threshold), None)
        c["firstHitMS"] = None if crossing is None else crossing // 4 * 160 + 295
        c["relativeToNameEndMS"] = (c["firstHitMS"] - c["voicedEndMS"]
                                    if crossing is not None and c["voicedEndMS"] is not None else None)
        c["scores"] = [round(value, 5) if value is not None else None for value in c["scores"]]
    return dict(revision=spec["revision"], platform=platform.platform(), thresholds=thresholds, globalThreshold=global_threshold,
                inputSHA256=hashlib.sha256(manifest.read_bytes()).hexdigest(), cases=cases, failures=failures)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--input", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    result = run(args.input)
    encoded = json.dumps(result, ensure_ascii=False, indent=2, allow_nan=False)
    with args.output.open("x") as stream:
        stream.write(encoded)
    raise SystemExit(bool(result["failures"]))
