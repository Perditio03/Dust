import json
import re
from collections import Counter, defaultdict


def strip_html(s: str) -> str:
	if not s:
		return ""
	s = re.sub(r"<br\s*/?>", "\n", s)
	s = re.sub(r"</?b>", "", s)
	s = re.sub(r"<[^>]+>", "", s)
	return s.strip()


def main() -> None:
	data = json.load(open("cards.json", encoding="utf-8"))
	C = data.get("C", {})
	A = data.get("A", {})

	regexes = {
		"启动": r"启动[:：]",
		"持续": r"持续[:：]",
		"触发": r"触发[:：]",
		"消耗冥想": r"消耗\d+个冥想骰",
		"消耗攻击": r"消耗\d+个攻击骰",
		"消耗防御": r"消耗\d+个防御骰",
		"弃置对方": r"弃置对方",
		"获得能力骰": r"获得\d+个能力骰",
		"伤害加成": r"伤害\+\d+",
		"速度加成": r"速度\+\d+",
		"意志加成": r"意志\+\d+",
		"最多触发": r"最多触发\d+次",
		"回合开始": r"回合开始",
		"造成伤害后": r"造成伤害后",
		"重掷": r"重掷",
		"不可抵挡": r"不可抵挡",
		"充能": r"充能",
		"必杀": r"必杀",
	}

	patterns: Counter[str] = Counter()
	examples: dict[str, list[tuple[str, str, str]]] = defaultdict(list)

	skills: list[tuple[str, str, str, str, int | None]] = []
	for k, v in C.items():
		skills.append(
			(
				f"C{k}",
				v.get("Cname", ""),
				strip_html(v.get("Cabi1", "")),
				strip_html(v.get("Cabi2", "")),
				v.get("column"),
			)
		)
	for k, v in A.items():
		skills.append(
			(
				f"A{k}",
				v.get("Aname", ""),
				strip_html(v.get("Aabi1", "")),
				strip_html(v.get("Aabi2", "")),
				v.get("column"),
			)
		)

	def scan(text: str, card_id: str, side: str) -> None:
		if not text:
			return
		for name, rx in regexes.items():
			if re.search(rx, text):
				patterns[name] += 1
				if len(examples[name]) < 6:
					examples[name].append((card_id, side, text.split("\n")[0]))

	for card_id, _name, a1, a2, _col in skills:
		scan(a1, card_id, "abi1")
		scan(a2, card_id, "abi2")

	print("Artifacts count", len(skills))
	print("Top patterns", patterns.most_common(25))
	for k in sorted(patterns.keys()):
		print("\n", k, "examples:")
		for ex in examples[k]:
			print(" ", ex)

	empt = [s for s in skills if (not s[2] and not s[3])]
	print("\nEmpty skill entries", len(empt))
	print(empt[:20])

	# Dump all skill headers for quick manual review
	print("\nSkill list heads:")
	for card_id, nm, a1, a2, col in sorted(skills, key=lambda x: x[0]):
		print(f"{card_id} col={col} {nm}")
		if a1:
			print("  abi1:", a1.split("\n")[0])
		if a2:
			print("  abi2:", a2.split("\n")[0])


if __name__ == "__main__":
	main()

