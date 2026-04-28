# Artifact Timing Matrix

Source of truth: `CardCatalog.get_all_timing_profiles(["C", "A"])`.

This snapshot is focused on C/A artifacts for the playable demo track.

## Coverage

- Card count: 44
- Skill slot count: 102
- Missing timing profiles: 0
- Snapshot JSON: `docs/artifact_timing_registry.json`

## Timing Points

- `turn_start`
- `supply_before` / `supply_after`
- `reroll_start` / `reroll_after` / `reroll_end`
- `dust_rise_activate` / `dust_rise_charge` / `dust_rise_skip`
- `main_phase_start` / `main_phase_end`
- `skill_declare` / `skill_cost_paid` / `ultimate_declare`
- `attack_declare` / `attack_created` / `defense_check` / `attack_blocked`
- `damage_before` / `damage_after` / `true_damage_before` / `heal_after`
- `turn_end` / `continuous`

## Regenerate

```powershell
./Godot_v4.6.2-stable_win64_console.exe --headless --script res://Scripts/Tools/HeadlessRunner.gd run_scenario timing_registry_dump
```

## Matrix Snapshot

### 001
- `left`: kind=`startup`; timings=`skill_declare, skill_cost_paid, turn_end`; prompt=`-`; needs_prompt=`no`; notes=`-`
- `right`: kind=`trigger`; timings=`damage_after`; prompt=`raincut_move`; needs_prompt=`yes`; notes=`-`

### 002
- `left`: kind=`continuous`; timings=`continuous`; prompt=`-`; needs_prompt=`yes`; notes=`target:die`
- `right`: kind=`startup`; timings=`skill_declare, skill_cost_paid`; prompt=`-`; needs_prompt=`yes`; notes=`target:die`

### 003
- `left`: kind=`ultimate`; timings=`dust_rise_charge, ultimate_declare`; prompt=`-`; needs_prompt=`yes`; notes=`target:die, damage:true`
- `right`: kind=`passive`; timings=`continuous`; prompt=`-`; needs_prompt=`no`; notes=`-`
- `ultimate`: kind=`ultimate`; timings=`dust_rise_charge, ultimate_declare`; prompt=`-`; needs_prompt=`yes`; notes=`target:die, damage:true`

### 004
- `left`: kind=`startup`; timings=`skill_declare, skill_cost_paid`; prompt=`-`; needs_prompt=`no`; notes=`-`
- `right`: kind=`trigger`; timings=`continuous, attack_blocked`; prompt=`-`; needs_prompt=`yes`; notes=`interaction:cancel, damage:true`

### 005
- `left`: kind=`startup`; timings=`skill_declare, skill_cost_paid`; prompt=`-`; needs_prompt=`yes`; notes=`target:die`
- `right`: kind=`startup`; timings=`skill_declare, skill_cost_paid`; prompt=`-`; needs_prompt=`no`; notes=`-`

### 006
- `left`: kind=`ultimate`; timings=`dust_rise_charge, ultimate_declare`; prompt=`-`; needs_prompt=`no`; notes=`-`
- `right`: kind=`passive`; timings=`continuous`; prompt=`-`; needs_prompt=`no`; notes=`-`
- `ultimate`: kind=`ultimate`; timings=`dust_rise_charge, ultimate_declare`; prompt=`-`; needs_prompt=`no`; notes=`-`

### 007
- `left`: kind=`startup`; timings=`skill_declare, skill_cost_paid`; prompt=`-`; needs_prompt=`yes`; notes=`target:die, damage:true`
- `right`: kind=`startup`; timings=`skill_declare, skill_cost_paid`; prompt=`-`; needs_prompt=`yes`; notes=`target:die, damage:true`

### 008
- `left`: kind=`continuous`; timings=`continuous, turn_start`; prompt=`-`; needs_prompt=`no`; notes=`-`
- `right`: kind=`startup`; timings=`skill_declare, skill_cost_paid`; prompt=`-`; needs_prompt=`no`; notes=`damage:true`

### 009
- `left`: kind=`ultimate`; timings=`dust_rise_charge, ultimate_declare`; prompt=`-`; needs_prompt=`yes`; notes=`target:die, interaction:cancel, damage:true`
- `right`: kind=`passive`; timings=`continuous`; prompt=`-`; needs_prompt=`no`; notes=`-`
- `ultimate`: kind=`ultimate`; timings=`dust_rise_charge, ultimate_declare, true_damage_before`; prompt=`-`; needs_prompt=`yes`; notes=`target:die, interaction:cancel, damage:true`

### 01
- `left`: kind=`continuous`; timings=`continuous`; prompt=`select_die`; needs_prompt=`yes`; notes=`target:zone, target:die`
- `passive`: kind=`passive`; timings=`continuous`; prompt=`-`; needs_prompt=`yes`; notes=`target:die`
- `right`: kind=`trigger`; timings=`continuous`; prompt=`-`; needs_prompt=`yes`; notes=`target:die`
- `ultimate`: kind=`ultimate`; timings=`ultimate_declare`; prompt=`-`; needs_prompt=`no`; notes=`-`

### 010
- `left`: kind=`continuous`; timings=`continuous`; prompt=`-`; needs_prompt=`yes`; notes=`target:die`
- `right`: kind=`trigger`; timings=`supply_after, heal_after`; prompt=`-`; needs_prompt=`yes`; notes=`target:die, damage:true`

### 011
- `left`: kind=`trigger`; timings=`skill_declare, skill_cost_paid, attack_created`; prompt=`-`; needs_prompt=`yes`; notes=`-`
- `right`: kind=`trigger`; timings=`skill_declare, skill_cost_paid`; prompt=`-`; needs_prompt=`yes`; notes=`target:die`

### 012
- `left`: kind=`ultimate`; timings=`continuous, ultimate_declare`; prompt=`-`; needs_prompt=`yes`; notes=`target:zone`
- `right`: kind=`passive`; timings=`continuous`; prompt=`-`; needs_prompt=`no`; notes=`-`
- `ultimate`: kind=`ultimate`; timings=`continuous, ultimate_declare`; prompt=`-`; needs_prompt=`yes`; notes=`target:zone`

### 013
- `left`: kind=`trigger`; timings=`continuous`; prompt=`-`; needs_prompt=`yes`; notes=`-`
- `right`: kind=`trigger`; timings=`continuous, reroll_end, attack_blocked`; prompt=`-`; needs_prompt=`yes`; notes=`target:die`

### 014
- `left`: kind=`activation`; timings=`dust_rise_activate`; prompt=`-`; needs_prompt=`yes`; notes=`target:die, damage:true`
- `right`: kind=`activation`; timings=`dust_rise_activate`; prompt=`-`; needs_prompt=`yes`; notes=`target:die, damage:true`

### 015
- `left`: kind=`ultimate`; timings=`continuous, ultimate_declare, turn_end`; prompt=`-`; needs_prompt=`no`; notes=`-`
- `right`: kind=`passive`; timings=`continuous`; prompt=`-`; needs_prompt=`no`; notes=`-`
- `ultimate`: kind=`ultimate`; timings=`continuous, ultimate_declare, turn_end`; prompt=`-`; needs_prompt=`no`; notes=`-`

### 016
- `left`: kind=`activation`; timings=`continuous, dust_rise_activate`; prompt=`select_die`; needs_prompt=`yes`; notes=`target:die, damage:true`
- `right`: kind=`startup`; timings=`skill_declare, skill_cost_paid`; prompt=`select_die`; needs_prompt=`yes`; notes=`target:die, damage:true`

### 017
- `left`: kind=`trigger`; timings=`reroll_end`; prompt=`-`; needs_prompt=`yes`; notes=`target:die, damage:true`
- `right`: kind=`startup`; timings=`continuous, skill_declare, skill_cost_paid, damage_after, heal_after`; prompt=`-`; needs_prompt=`no`; notes=`damage:true`

### 018
- `left`: kind=`ultimate`; timings=`continuous, ultimate_declare, damage_after`; prompt=`-`; needs_prompt=`yes`; notes=`target:die`
- `right`: kind=`passive`; timings=`continuous`; prompt=`-`; needs_prompt=`no`; notes=`-`
- `ultimate`: kind=`ultimate`; timings=`continuous, ultimate_declare, damage_after`; prompt=`-`; needs_prompt=`yes`; notes=`target:die`

### 019
- `left`: kind=`trigger`; timings=`damage_after`; prompt=`-`; needs_prompt=`yes`; notes=`-`
- `right`: kind=`startup`; timings=`skill_declare, skill_cost_paid`; prompt=`select_die`; needs_prompt=`yes`; notes=`target:die`

### 02
- `left`: kind=`continuous`; timings=`continuous`; prompt=`-`; needs_prompt=`yes`; notes=`-`
- `passive`: kind=`passive`; timings=`continuous`; prompt=`-`; needs_prompt=`yes`; notes=`-`
- `right`: kind=`trigger`; timings=`continuous`; prompt=`-`; needs_prompt=`yes`; notes=`interaction:cancel`
- `ultimate`: kind=`ultimate`; timings=`ultimate_declare`; prompt=`-`; needs_prompt=`yes`; notes=`target:die`

### 020
- `left`: kind=`activation`; timings=`continuous, dust_rise_activate`; prompt=`-`; needs_prompt=`yes`; notes=`interaction:cancel`
- `right`: kind=`activation`; timings=`continuous, dust_rise_activate`; prompt=`-`; needs_prompt=`yes`; notes=`interaction:cancel`

### 021
- `left`: kind=`activation`; timings=`continuous, dust_rise_activate, heal_after`; prompt=`-`; needs_prompt=`yes`; notes=`damage:true`
- `right`: kind=`passive`; timings=`continuous`; prompt=`-`; needs_prompt=`no`; notes=`-`
- `ultimate`: kind=`ultimate`; timings=`continuous, dust_rise_activate, ultimate_declare, heal_after`; prompt=`-`; needs_prompt=`yes`; notes=`damage:true`

### 022
- `left`: kind=`startup`; timings=`skill_declare, skill_cost_paid`; prompt=`-`; needs_prompt=`yes`; notes=`target:die`
- `right`: kind=`trigger`; timings=`attack_declare`; prompt=`choice`; needs_prompt=`yes`; notes=`-`

### 023
- `left`: kind=`startup`; timings=`skill_declare, skill_cost_paid`; prompt=`-`; needs_prompt=`yes`; notes=`target:die`
- `right`: kind=`startup`; timings=`skill_declare, skill_cost_paid`; prompt=`select_die`; needs_prompt=`yes`; notes=`target:die`

### 024
- `left`: kind=`ultimate`; timings=`dust_rise_charge, ultimate_declare`; prompt=`select_die_then_zone`; needs_prompt=`yes`; notes=`target:any_player, target:zone, target:die`
- `right`: kind=`passive`; timings=`continuous`; prompt=`-`; needs_prompt=`no`; notes=`-`
- `ultimate`: kind=`ultimate`; timings=`dust_rise_charge, ultimate_declare`; prompt=`select_die_then_zone`; needs_prompt=`yes`; notes=`target:any_player, target:zone, target:die`

### 025
- `left`: kind=`continuous`; timings=`continuous`; prompt=`-`; needs_prompt=`yes`; notes=`target:die`
- `right`: kind=`trigger`; timings=`continuous, attack_blocked`; prompt=`-`; needs_prompt=`yes`; notes=`target:die`

### 026
- `left`: kind=`continuous`; timings=`continuous, reroll_end`; prompt=`select_die`; needs_prompt=`yes`; notes=`target:die`
- `right`: kind=`trigger`; timings=`continuous`; prompt=`-`; needs_prompt=`yes`; notes=`target:die`

### 027
- `left`: kind=`ultimate`; timings=`dust_rise_charge, ultimate_declare, reroll_after, turn_end`; prompt=`select_die`; needs_prompt=`yes`; notes=`target:die, damage:true`
- `right`: kind=`passive`; timings=`continuous`; prompt=`-`; needs_prompt=`no`; notes=`-`
- `ultimate`: kind=`ultimate`; timings=`dust_rise_charge, ultimate_declare, reroll_after, turn_end`; prompt=`select_die`; needs_prompt=`yes`; notes=`target:die, damage:true`

### 028
- `left`: kind=`activation`; timings=`dust_rise_activate, turn_end`; prompt=`-`; needs_prompt=`no`; notes=`-`
- `right`: kind=`activation`; timings=`dust_rise_activate, turn_end`; prompt=`-`; needs_prompt=`no`; notes=`-`

### 029
- `left`: kind=`continuous`; timings=`continuous, supply_after`; prompt=`-`; needs_prompt=`yes`; notes=`target:die`
- `right`: kind=`activation`; timings=`dust_rise_activate, heal_after`; prompt=`-`; needs_prompt=`yes`; notes=`target:die`

### 03
- `left`: kind=`passive`; timings=`continuous`; prompt=`-`; needs_prompt=`yes`; notes=`target:die`
- `passive`: kind=`passive`; timings=`continuous`; prompt=`-`; needs_prompt=`no`; notes=`-`
- `right`: kind=`trigger`; timings=`continuous`; prompt=`-`; needs_prompt=`yes`; notes=`target:die`
- `ultimate`: kind=`ultimate`; timings=`continuous, ultimate_declare`; prompt=`-`; needs_prompt=`no`; notes=`-`

### 030
- `left`: kind=`ultimate`; timings=`continuous, ultimate_declare, heal_after`; prompt=`-`; needs_prompt=`no`; notes=`-`
- `right`: kind=`passive`; timings=`continuous`; prompt=`-`; needs_prompt=`no`; notes=`-`
- `ultimate`: kind=`ultimate`; timings=`continuous, ultimate_declare, heal_after`; prompt=`-`; needs_prompt=`no`; notes=`-`

### 031
- `left`: kind=`continuous`; timings=`continuous, damage_after`; prompt=`-`; needs_prompt=`no`; notes=`damage:true`
- `right`: kind=`activation`; timings=`dust_rise_activate`; prompt=`-`; needs_prompt=`yes`; notes=`target:die, damage:true`

### 032
- `left`: kind=`continuous`; timings=`continuous, main_phase_end`; prompt=`-`; needs_prompt=`yes`; notes=`target:die`
- `right`: kind=`startup`; timings=`continuous, skill_declare, skill_cost_paid`; prompt=`-`; needs_prompt=`no`; notes=`-`

### 033
- `left`: kind=`charge`; timings=`continuous, dust_rise_charge, turn_end, heal_after`; prompt=`select_die`; needs_prompt=`yes`; notes=`target:die`
- `right`: kind=`passive`; timings=`continuous`; prompt=`-`; needs_prompt=`no`; notes=`-`
- `ultimate`: kind=`ultimate`; timings=`continuous, dust_rise_charge, ultimate_declare, turn_end, heal_after`; prompt=`select_die`; needs_prompt=`yes`; notes=`target:die`

### 034
- `left`: kind=`activation`; timings=`continuous, dust_rise_activate`; prompt=`-`; needs_prompt=`yes`; notes=`target:die`
- `right`: kind=`activation`; timings=`dust_rise_activate, attack_created, defense_check`; prompt=`-`; needs_prompt=`yes`; notes=`interaction:cancel`

### 035
- `left`: kind=`continuous`; timings=`continuous, main_phase_start`; prompt=`-`; needs_prompt=`yes`; notes=`target:die`
- `right`: kind=`startup`; timings=`skill_declare, skill_cost_paid`; prompt=`select_die`; needs_prompt=`yes`; notes=`target:any_player, target:die, damage:true`

### 036
- `left`: kind=`ultimate`; timings=`dust_rise_charge, ultimate_declare, heal_after`; prompt=`select_die`; needs_prompt=`yes`; notes=`target:any_player, target:die, damage:true`
- `right`: kind=`passive`; timings=`continuous`; prompt=`-`; needs_prompt=`no`; notes=`-`
- `ultimate`: kind=`ultimate`; timings=`dust_rise_charge, ultimate_declare, heal_after`; prompt=`select_die`; needs_prompt=`yes`; notes=`target:any_player, target:die, damage:true`

### 04
- `left`: kind=`continuous`; timings=`continuous, heal_after`; prompt=`-`; needs_prompt=`no`; notes=`damage:true`
- `passive`: kind=`ultimate`; timings=`ultimate_declare, heal_after`; prompt=`-`; needs_prompt=`no`; notes=`damage:true`
- `right`: kind=`ultimate`; timings=`ultimate_declare`; prompt=`-`; needs_prompt=`yes`; notes=`target:die`
- `ultimate`: kind=`ultimate`; timings=`ultimate_declare`; prompt=`-`; needs_prompt=`no`; notes=`-`

### 05
- `left`: kind=`continuous`; timings=`continuous`; prompt=`-`; needs_prompt=`no`; notes=`-`
- `passive`: kind=`passive`; timings=`continuous`; prompt=`-`; needs_prompt=`no`; notes=`-`
- `right`: kind=`trigger`; timings=`damage_after`; prompt=`-`; needs_prompt=`yes`; notes=`target:die`
- `ultimate`: kind=`ultimate`; timings=`ultimate_declare`; prompt=`-`; needs_prompt=`no`; notes=`damage:true`

### 06
- `left`: kind=`continuous`; timings=`continuous`; prompt=`-`; needs_prompt=`yes`; notes=`target:die`
- `passive`: kind=`passive`; timings=`continuous`; prompt=`-`; needs_prompt=`no`; notes=`-`
- `right`: kind=`startup`; timings=`skill_declare, skill_cost_paid`; prompt=`choice`; needs_prompt=`yes`; notes=`damage:true`
- `ultimate`: kind=`ultimate`; timings=`continuous, ultimate_declare`; prompt=`-`; needs_prompt=`no`; notes=`-`

### 07
- `left`: kind=`continuous`; timings=`continuous`; prompt=`-`; needs_prompt=`no`; notes=`-`
- `passive`: kind=`passive`; timings=`continuous`; prompt=`-`; needs_prompt=`no`; notes=`-`
- `right`: kind=`trigger`; timings=`continuous`; prompt=`-`; needs_prompt=`yes`; notes=`-`
- `ultimate`: kind=`ultimate`; timings=`ultimate_declare`; prompt=`-`; needs_prompt=`yes`; notes=`target:die`

### 08
- `left`: kind=`continuous`; timings=`continuous`; prompt=`-`; needs_prompt=`no`; notes=`damage:true`
- `passive`: kind=`passive`; timings=`turn_start`; prompt=`-`; needs_prompt=`no`; notes=`damage:true`
- `right`: kind=`trigger`; timings=`continuous`; prompt=`-`; needs_prompt=`yes`; notes=`-`
- `ultimate`: kind=`ultimate`; timings=`continuous, ultimate_declare`; prompt=`-`; needs_prompt=`no`; notes=`damage:true`

### 09
- `left`: kind=`continuous`; timings=`continuous`; prompt=`-`; needs_prompt=`no`; notes=`-`
- `passive`: kind=`passive`; timings=`heal_after`; prompt=`-`; needs_prompt=`yes`; notes=`interaction:cancel`
- `right`: kind=`continuous`; timings=`continuous, main_phase_end`; prompt=`-`; needs_prompt=`yes`; notes=`target:die`
- `ultimate`: kind=`ultimate`; timings=`ultimate_declare, turn_end`; prompt=`-`; needs_prompt=`no`; notes=`-`

### 10
- `left`: kind=`trigger`; timings=`continuous`; prompt=`-`; needs_prompt=`yes`; notes=`target:die`
- `passive`: kind=`passive`; timings=`continuous`; prompt=`-`; needs_prompt=`yes`; notes=`target:zone, target:die`
- `right`: kind=`trigger`; timings=`heal_after`; prompt=`-`; needs_prompt=`yes`; notes=`damage:true`
- `ultimate`: kind=`ultimate`; timings=`continuous, ultimate_declare`; prompt=`-`; needs_prompt=`no`; notes=`-`

### 11
- `left`: kind=`continuous`; timings=`continuous`; prompt=`-`; needs_prompt=`no`; notes=`-`
- `passive`: kind=`passive`; timings=`continuous`; prompt=`-`; needs_prompt=`no`; notes=`-`
- `right`: kind=`continuous`; timings=`continuous, turn_end`; prompt=`-`; needs_prompt=`no`; notes=`damage:true`
- `ultimate`: kind=`ultimate`; timings=`continuous, ultimate_declare`; prompt=`-`; needs_prompt=`no`; notes=`interaction:cancel`

### 12
- `left`: kind=`continuous`; timings=`continuous, heal_after`; prompt=`-`; needs_prompt=`yes`; notes=`target:die`
- `passive`: kind=`passive`; timings=`continuous`; prompt=`-`; needs_prompt=`yes`; notes=`-`
- `right`: kind=`trigger`; timings=`damage_after`; prompt=`-`; needs_prompt=`yes`; notes=`-`
- `ultimate`: kind=`ultimate`; timings=`ultimate_declare`; prompt=`-`; needs_prompt=`yes`; notes=`target:die, damage:true`

### 13
- `passive`: kind=`passive`; timings=`continuous`; prompt=`-`; needs_prompt=`yes`; notes=`target:zone, target:die`

### 14
- `passive`: kind=`passive`; timings=`continuous`; prompt=`-`; needs_prompt=`no`; notes=`damage:true`

### 15
- `passive`: kind=`passive`; timings=`turn_start`; prompt=`-`; needs_prompt=`yes`; notes=`target:die`

### 16
- `passive`: kind=`passive`; timings=`continuous`; prompt=`-`; needs_prompt=`no`; notes=`-`

### 17
- `passive`: kind=`passive`; timings=`continuous`; prompt=`-`; needs_prompt=`yes`; notes=`target:zone, target:die`

### 18
- `passive`: kind=`passive`; timings=`continuous`; prompt=`-`; needs_prompt=`yes`; notes=`-`

### A01
- `left`: kind=`ultimate`; timings=`dust_rise_charge, ultimate_declare`; prompt=`-`; needs_prompt=`yes`; notes=`target:die`
- `right`: kind=`passive`; timings=`continuous`; prompt=`-`; needs_prompt=`no`; notes=`-`
- `ultimate`: kind=`ultimate`; timings=`dust_rise_charge, ultimate_declare`; prompt=`-`; needs_prompt=`yes`; notes=`target:die`

### A02
- `left`: kind=`continuous`; timings=`continuous`; prompt=`-`; needs_prompt=`yes`; notes=`target:die`
- `right`: kind=`trigger`; timings=`supply_after`; prompt=`-`; needs_prompt=`yes`; notes=`target:die, damage:true`

### A03
- `left`: kind=`activation`; timings=`continuous, dust_rise_activate`; prompt=`-`; needs_prompt=`yes`; notes=`target:die`
- `right`: kind=`activation`; timings=`dust_rise_activate, attack_created, defense_check`; prompt=`-`; needs_prompt=`yes`; notes=`interaction:cancel`

### A04
- `left`: kind=`activation`; timings=`continuous, dust_rise_activate`; prompt=`-`; needs_prompt=`yes`; notes=`interaction:cancel`
- `right`: kind=`activation`; timings=`continuous, dust_rise_activate`; prompt=`-`; needs_prompt=`yes`; notes=`interaction:cancel`

### A05
- `left`: kind=`activation`; timings=`dust_rise_activate, turn_end`; prompt=`-`; needs_prompt=`no`; notes=`-`
- `right`: kind=`activation`; timings=`dust_rise_activate, turn_end`; prompt=`-`; needs_prompt=`no`; notes=`-`

### A06
- `left`: kind=`continuous`; timings=`continuous, damage_after`; prompt=`-`; needs_prompt=`no`; notes=`-`
- `right`: kind=`continuous`; timings=`continuous`; prompt=`-`; needs_prompt=`no`; notes=`-`

### A07
- `left`: kind=`ultimate`; timings=`dust_rise_charge, ultimate_declare, turn_end`; prompt=`-`; needs_prompt=`no`; notes=`-`
- `right`: kind=`passive`; timings=`continuous`; prompt=`-`; needs_prompt=`no`; notes=`-`
- `ultimate`: kind=`ultimate`; timings=`dust_rise_charge, ultimate_declare, turn_end`; prompt=`-`; needs_prompt=`no`; notes=`-`

### A08
- `left`: kind=`trigger`; timings=`attack_created`; prompt=`-`; needs_prompt=`yes`; notes=`-`
- `right`: kind=`trigger`; timings=`attack_blocked`; prompt=`-`; needs_prompt=`yes`; notes=`-`
