import json
with open('cards.json', 'r', encoding='utf-8') as f:
    d = json.load(f)['C']
with open('cards_dump.txt', 'w', encoding='utf-8') as f2:
    for k, v in d.items():
        f2.write(f"{k}: {v.get('Cname')} (Col {v.get('column')})\n A1: {v.get('Cabi1')}\n A2: {v.get('Cabi2')}\n\n")
