class_name TokenStatus
extends RefCounted

## Pure status-effect, health-band, and player-visibility rules for BoardTokens.
##
## Standardizes tabletop RPG conditions (badge codes, ThemeColors semantic roles, input
## sanitization) and defines exact vs qualitative HP exposure so Players never learn hidden
## enemy exact HP or hidden/FoW-shrouded token locations from on-board overlays or menus.

enum HealthBand { FULL, HEALTHY, BLOODIED, DOWN }

## HP share at or below which a living token is bloodied (50% HP).
const BLOODIED_SHARE := 0.5
## Hard caps against oversized or hostile status effect lists.
const MAX_EFFECTS_PER_TOKEN := 12
const MAX_EFFECT_LEN := 28
## Maximum status pill badges drawn on one board token before collapsing overflow into "+N".
const MAX_VISIBLE_BADGES := 4

## Standard tabletop RPG conditions offered as quick toggles in TokenContextMenu.
const STANDARD_CONDITIONS: Array[String] = [
	"Poisoned",
	"Stunned",
	"Prone",
	"Burning",
	"Concentration",
	"Blessed",
	"Invisible",
	"Restrained",
]

## Short 3-letter badge tags for standard conditions (case-insensitive keys).
const STANDARD_TAGS := {
	"poisoned": "PSN",
	"stunned": "STN",
	"prone": "PRN",
	"burning": "BRN",
	"concentration": "CON",
	"blessed": "BLS",
	"invisible": "INV",
	"restrained": "RST",
}

## Semantic ThemeColors roles for standard condition badges (never literal Color values).
const STANDARD_ROLES := {
	"poisoned": ThemeColors.SUCCESS,
	"stunned": ThemeColors.WARNING,
	"prone": ThemeColors.TEXT_SOFT,
	"burning": ThemeColors.DANGER,
	"concentration": ThemeColors.ACCENT,
	"blessed": ThemeColors.ACCENT,
	"invisible": ThemeColors.TEXT_SOFT,
	"restrained": ThemeColors.WARNING,
}


## Sanitizes one status effect name: strips whitespace and control chars, clamps to MAX_EFFECT_LEN.
static func normalize_effect(raw: String) -> String:
	var cleaned := ""
	for i in raw.length():
		var code := raw.unicode_at(i)
		if code >= 32 and code != 127:
			cleaned += raw[i]
	cleaned = cleaned.strip_edges()
	if cleaned.length() > MAX_EFFECT_LEN:
		cleaned = cleaned.substr(0, MAX_EFFECT_LEN).strip_edges()
	return cleaned


## Sanitizes an arbitrary untrusted array into a deduplicated, bounded Array[String].
static func normalize_list(raw: Variant) -> Array[String]:
	var out: Array[String] = []
	if not raw is Array:
		return out
	var seen := {}
	for item in raw as Array:
		if out.size() >= MAX_EFFECTS_PER_TOKEN:
			break
		if not item is String:
			continue
		var norm := normalize_effect(item as String)
		if norm.is_empty():
			continue
		var key := norm.to_lower()
		if seen.has(key):
			continue
		seen[key] = true
		out.append(norm)
	return out


## True when `effects` contains `effect` (case-insensitive after normalization).
static func has_effect(effects: Array[String], effect: String) -> bool:
	var target := normalize_effect(effect).to_lower()
	if target.is_empty():
		return false
	for item in effects:
		if item.to_lower() == target:
			return true
	return false


## Short 3-character uppercase badge code for a status effect name.
static func short_tag(effect: String) -> String:
	var norm := normalize_effect(effect)
	if norm.is_empty():
		return ""
	var key := norm.to_lower()
	if STANDARD_TAGS.has(key):
		return String(STANDARD_TAGS[key])
	var letters := ""
	for i in norm.length():
		var ch := norm[i]
		var code := norm.unicode_at(i)
		var is_alnum := (
			(code >= 48 and code <= 57)
			or (code >= 65 and code <= 90)
			or (code >= 97 and code <= 122)
		)
		if is_alnum:
			letters += ch.to_upper()
			if letters.length() == 3:
				break
	return letters if not letters.is_empty() else norm.substr(0, mini(3, norm.length())).to_upper()


## Semantic ThemeColors role for `effect`'s badge accent.
static func badge_role(effect: String) -> StringName:
	var key := normalize_effect(effect).to_lower()
	if STANDARD_ROLES.has(key):
		return STANDARD_ROLES[key] as StringName
	return ThemeColors.STATE


## Clamped HP ratio in [0.0, 1.0]; returns 1.0 when `max_hp <= 0`.
static func health_ratio(hp: int, max_hp: int) -> float:
	if max_hp <= 0:
		return 1.0
	return clampf(float(hp) / float(max_hp), 0.0, 1.0)


## True when a living token is at or below BLOODIED_SHARE (50%) of its max HP.
static func is_bloodied(hp: int, max_hp: int) -> bool:
	return max_hp > 0 and hp > 0 and float(hp) / float(max_hp) <= BLOODIED_SHARE


## Qualitative health band for `hp` / `max_hp`.
static func health_band(hp: int, max_hp: int) -> HealthBand:
	if max_hp <= 0:
		return HealthBand.FULL
	if hp <= 0:
		return HealthBand.DOWN
	if hp >= max_hp:
		return HealthBand.FULL
	if float(hp) / float(max_hp) <= BLOODIED_SHARE:
		return HealthBand.BLOODIED
	return HealthBand.HEALTHY


## Quantized qualitative bar fill ratio for non-controlled enemies in Player view so Players
## cannot infer exact enemy HP from continuous pixel width: Full=1.0, Healthy=0.75, Bloodied=0.40,
## Down=0.0.
static func qualitative_ratio(hp: int, max_hp: int) -> float:
	match health_band(hp, max_hp):
		HealthBand.DOWN:
			return 0.0
		HealthBand.BLOODIED:
			return 0.4
		HealthBand.HEALTHY:
			return 0.75
		_:
			return 1.0


## Short qualitative health text shown when bloodied or down (color is never the only cue).
static func health_cue_text(hp: int, max_hp: int) -> String:
	match health_band(hp, max_hp):
		HealthBand.DOWN:
			return "DOWN"
		HealthBand.BLOODIED:
			return "BLOODIED"
		_:
			return ""


## ThemeColors role for a health band's painted arc/bar.
static func health_role(band: HealthBand) -> StringName:
	match band:
		HealthBand.DOWN:
			return ThemeColors.DANGER
		HealthBand.BLOODIED:
			return ThemeColors.WARNING
		_:
			return ThemeColors.SUCCESS


## Decides what on-board health and status chrome `viewer` may see for a token.
## Strictly hides everything for GM-hidden or FoW-hidden tokens in Player view, and never
## exposes exact HP ratio/numbers on non-controlled enemies to Players.
static func visible_overlay_info(
	hp: int,
	max_hp: int,
	is_alive_val: bool,
	effects: Array[String],
	visible_to_players: bool,
	hidden_by_fow: bool,
	is_gm_view: bool,
	has_control: bool,
	show_enemy_bars: bool = true,
) -> Dictionary:
	if not is_gm_view and (not visible_to_players or hidden_by_fow):
		return {
			"visible": false,
			"show_bar": false,
			"show_exact": false,
			"ratio": 0.0,
			"band": HealthBand.FULL,
			"cue_text": "",
			"badges": [] as Array[String],
		}
	var eff_hp := 0 if not is_alive_val else hp
	var band := health_band(eff_hp, max_hp)
	var show_exact := is_gm_view or has_control
	var ratio := health_ratio(eff_hp, max_hp) if show_exact else qualitative_ratio(eff_hp, max_hp)
	var damaged := max_hp > 0 and (eff_hp < max_hp or not is_alive_val)
	var show_bar := damaged and (show_exact or show_enemy_bars)
	var cue := health_cue_text(eff_hp, max_hp)
	return {
		"visible": true,
		"show_bar": show_bar,
		"show_exact": show_exact,
		"ratio": ratio,
		"band": band,
		"cue_text": cue,
		"badges": effects.duplicate(),
	}
