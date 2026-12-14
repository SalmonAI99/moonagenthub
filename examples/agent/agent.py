"""Autonomous example: no SDK, control protocol or model required."""
from pathlib import Path
import os

instruction = Path(os.environ['MOONHARBOR_INSTRUCTION']).read_text()
if 'numbers.txt' in instruction:
    values = {int(x) for x in Path('numbers.txt').read_text().splitlines()}
    Path('sorted.txt').write_text(''.join(f'{x}\n' for x in sorted(values)))
else:
    Path('greeting.txt').write_text('Hello, MoonBit!\n')
print('Workspace updated')
