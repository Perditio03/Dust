import re
with open(r'e:\尘起\Scripts\Autoloads\SkillLogic.gd', 'r', encoding='utf-8') as f:
    text = f.read()

# mapping of id to artifact column index (0-based)
mapping = {
    '004': 0,
    '015': 2,
    '018': 2,
    '020': 1,
    '022': 0,
    '031': 0,
    'A04': 1
}

for k, col in mapping.items():
    # Replace int(p_state.get("004_counter", 0)) -> int(p_state.artifacts[0].get("stacks", 0))
    text = re.sub(r'int\(([^.]+)\.get\("' + k + r'_counter",\s*0\)\)', r'int(\1.artifacts[' + str(col) + r'].get("stacks", 0))', text)
    # Replace p_state["004_counter"] -> p_state.artifacts[0].stacks
    text = re.sub(r'([^.\[\]\s]+)\["' + k + r'_counter"\]', r'\1.artifacts[' + str(col) + r'].stacks', text)

with open(r'e:\尘起\Scripts\Autoloads\SkillLogic.gd', 'w', encoding='utf-8') as f:
    f.write(text)
