import json
import re


def strip_html(s: str) -> str:
	if not s:
		return ""
	s = re.sub(r"<br\s*/?>", "\n", s)
	s = re.sub(r"</?b>", "", s)
	s = re.sub(r"<[^>]+>", "", s)
	return s.strip()


def main() -> None:
	data = json.load(open("cards.json", encoding="utf-8"))

	rows = []
	for cid, v in sorted(data.get("C", {}).items(), key=lambda kv: int(kv[0])):
		rows.append(
			(
				f"{cid}",
				v.get("column"),
				v.get("Cname"),
				strip_html(v.get("CData", "")),
				strip_html(v.get("Cabi1", "")),
				strip_html(v.get("Cabi2", "")),
			)
		)
	for cid, v in sorted(data.get("A", {}).items(), key=lambda kv: int(kv[0])):
		rows.append(
			(
				f"A{cid}",
				v.get("column"),
				v.get("Aname"),
				strip_html(v.get("AData", "")),
				strip_html(v.get("Aabi1", "")),
				strip_html(v.get("Aabi2", "")),
			)
		)

	out = []
	out.append("# 神器技能一览\n")
	for cid, col, name, stats, a1, a2 in rows:
		out.append(f"## {cid}（第{col}列） {name}\n")
		if stats:
			out.append(f"**属性/分布**：{stats}\n")
		if a1:
			out.append("**技能1**\n")
			out.append("```\n" + a1 + "\n```\n")
		if a2:
			out.append("**技能2**\n")
			out.append("```\n" + a2 + "\n```\n")

	open(".trae/documents/artifact_abilities.md", "w", encoding="utf-8").write("\n".join(out))
	print("Wrote .trae/documents/artifact_abilities.md")


if __name__ == "__main__":
	main()

