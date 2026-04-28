extends RefCounted

const TURN_START := "turn_start"
const SUPPLY_BEFORE := "supply_before"
const SUPPLY_AFTER := "supply_after"
const REROLL_START := "reroll_start"
const REROLL_AFTER := "reroll_after"
const REROLL_END := "reroll_end"
const DUST_RISE_ACTIVATE := "dust_rise_activate"
const DUST_RISE_CHARGE := "dust_rise_charge"
const DUST_RISE_SKIP := "dust_rise_skip"
const MAIN_PHASE_START := "main_phase_start"
const MAIN_PHASE_END := "main_phase_end"
const SKILL_DECLARE := "skill_declare"
const SKILL_COST_PAID := "skill_cost_paid"
const ATTACK_DECLARE := "attack_declare"
const ATTACK_CREATED := "attack_created"
const DEFENSE_CHECK := "defense_check"
const ATTACK_BLOCKED := "attack_blocked"
const DAMAGE_BEFORE := "damage_before"
const DAMAGE_AFTER := "damage_after"
const TRUE_DAMAGE_BEFORE := "true_damage_before"
const HEAL_AFTER := "heal_after"
const TURN_END := "turn_end"
const CONTINUOUS := "continuous"
const ULTIMATE_DECLARE := "ultimate_declare"

static func all_points() -> Array:
	return [
		TURN_START,
		SUPPLY_BEFORE,
		SUPPLY_AFTER,
		REROLL_START,
		REROLL_AFTER,
		REROLL_END,
		DUST_RISE_ACTIVATE,
		DUST_RISE_CHARGE,
		DUST_RISE_SKIP,
		MAIN_PHASE_START,
		MAIN_PHASE_END,
		SKILL_DECLARE,
		SKILL_COST_PAID,
		ATTACK_DECLARE,
		ATTACK_CREATED,
		DEFENSE_CHECK,
		ATTACK_BLOCKED,
		DAMAGE_BEFORE,
		DAMAGE_AFTER,
		TRUE_DAMAGE_BEFORE,
		HEAL_AFTER,
		TURN_END,
		CONTINUOUS,
		ULTIMATE_DECLARE,
	]
