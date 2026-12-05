"""Package Xcode string catalogs as native Foundation localization tables."""
import json
from pathlib import Path
import plistlib
import sys


def tables(catalogs):
    output = {}
    for catalog in sorted(catalogs):
        data = json.loads(catalog.read_text(encoding='utf-8'))
        if data.get('sourceLanguage') != 'en' or data.get('version') != '1.0':
            raise ValueError(f'Unsupported Action string catalog: {catalog}')
        localized = {}
        for key, entry in data['strings'].items():
            variants = entry['localizations']
            for required in ('en', 'zh-Hans'):
                if required not in variants:
                    raise ValueError(f'{catalog}: missing {required} for {key}')
            for language, variant in variants.items():
                value = variant.get('stringUnit', {}).get('value')
                if not isinstance(value, str) or not value.strip():
                    raise ValueError(f'{catalog}: missing plain text for {key} ({language})')
                localized.setdefault(language, {})[key] = value
        for language, strings in localized.items():
            name = Path(language + '.lproj') / (catalog.stem + '.strings')
            if Path(language).name != language or name in output:
                raise ValueError(f'Invalid or duplicate localization table: {name}')
            output[name] = strings
    return output


if __name__ == '__main__':
    destination = Path(sys.argv[1])
    result = tables(map(Path, sys.argv[2:]))
    for name, values in result.items():
        file = destination / name
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(plistlib.dumps(values, fmt=plistlib.FMT_BINARY))
    for stale in destination.glob('*.lproj/*.strings'):
        if stale.relative_to(destination) not in result:
            stale.unlink()
