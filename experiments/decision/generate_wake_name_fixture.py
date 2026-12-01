"""Generate the synthetic development and held-out inputs used by the acoustic pilot."""
import argparse
import json
from pathlib import Path
import subprocess
import tempfile


def generate(root):
    rows = []
    languages = [
        ("en", "Jarvis", ["Samantha"], ["Daniel", "Karen", "Ralph"], ["Moira", "Fred"],
         ["Jarvis", "Jarvis take a photo", "John", "Jervis", "Jar", "Harvey", "The kettle is on the table"]),
        ("zh", "贾维斯", ["Tingting"], ["Meijia", "Eddy (Chinese (China mainland))"],
         ["Reed (Chinese (China mainland))", "Shelley (Chinese (China mainland))"],
         ["贾维斯", "贾维斯帮我拍照", "约翰", "贾维森", "贾维", "佳丽", "今天的天气怎么样"]),
    ]
    with tempfile.TemporaryDirectory() as scratch:
        aiff = Path(scratch) / "phrase.aiff"
        for lang, name, enrollment, development, holdout, phrases in languages:
            for group, voices in [("enroll", enrollment), ("dev", development), ("holdout", holdout)]:
                samples = ([(name, rate) for rate in (155, 180, 208)] if group == "enroll" else
                           [(text, rate) for text in phrases for rate in (158, 195)])
                for voice_id, voice in enumerate(voices):
                    for i, (phrase, rate) in enumerate(samples):
                        filename = f"{lang}-{group}-{voice_id}-{i}.wav"
                        subprocess.run(["say", "-v", voice, "-r", str(rate), "-o", str(aiff), phrase],
                                       check=True, timeout=30)
                        subprocess.run(["afconvert", "-f", "WAVE", "-d", "LEI16@16000", "-c", "1",
                                        str(aiff), str(root / filename)], check=True, timeout=15)
                        rows.append(dict(group=group, name=name, wav=filename, phrase=phrase,
                                         voice=voice, rate=rate, positive=phrase in phrases[:2]))
    (root / "input.json").write_text(json.dumps(rows, ensure_ascii=False))
    print(root / "input.json")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    args.output.mkdir(exist_ok=False)
    generate(args.output)
