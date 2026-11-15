class_name GameState
extends RefCounted

class ProgramEntry:
	var command_shortname: String = ""
	var repeat_count: int = 1
	var current_progress: int = 0
	var failed_this_cycle: bool = false
	var partial_failed_this_cycle: bool = false

	func to_dict() -> Dictionary:
		return {
			"command_shortname": command_shortname,
			"repeat_count": repeat_count,
			"current_progress": current_progress,
			"failed_this_cycle": failed_this_cycle,
			"partial_failed_this_cycle": partial_failed_this_cycle,
		}

	static func from_dict(data: Dictionary) -> ProgramEntry:
		var e := ProgramEntry.new()
		e.command_shortname = data.get("command_shortname", "")
		e.repeat_count = int(data.get("repeat_count", 1))
		e.current_progress = int(data.get("current_progress", 0))
		e.failed_this_cycle = bool(data.get("failed_this_cycle", false))
		e.partial_failed_this_cycle = bool(data.get("partial_failed_this_cycle", false))
		return e


class ProgramData:
	var commands: Array = []  # Array of ProgramEntry
	var processors_assigned: int = 0
	var instruction_pointer: int = 0

	func to_dict() -> Dictionary:
		var cmds: Array = []
		for entry: ProgramEntry in commands:
			cmds.append(entry.to_dict())
		return {
			"processors_assigned": processors_assigned,
			"instruction_pointer": instruction_pointer,
			"commands": cmds,
		}

	static func from_dict(data: Dictionary) -> ProgramData:
		var p := ProgramData.new()
		p.processors_assigned = int(data.get("processors_assigned", 0))
		p.instruction_pointer = int(data.get("instruction_pointer", 0))
		for cmd_data in data.get("commands", []):
			p.commands.append(ProgramEntry.from_dict(cmd_data))
		return p


class LaunchPadData:
	var resource_type: String = "none"
	var cargo_loaded: float = 0.0
	var status: int = 0   # use GameState.PAD_* constants
	var cooldown_ticks: int = 0
	var paused: bool = false

	func to_dict() -> Dictionary:
		return {
			"resource_type": resource_type,
			"cargo_loaded": cargo_loaded,
			"status": status,
			"cooldown_ticks": cooldown_ticks,
			"paused": paused,
		}

	static func from_dict(data: Dictionary) -> LaunchPadData:
		var pad := LaunchPadData.new()
		pad.resource_type = data.get("resource_type", "none")
		pad.paused = bool(data.get("paused", false))
		pad.cargo_loaded = float(data.get("cargo_loaded", 0.0))
		pad.status = int(data.get("status", 0))
		pad.cooldown_ticks = int(data.get("cooldown_ticks", 0))
		return pad


class LaunchRecord:
	var resource_type: String = ""
	var quantity: float = 0.0
	var credits_earned: float = 0.0
	var tick: int = 0
	var notification_message: String = ""  # non-empty = notification, not a player launch
	var source_type: String = ""  # "player", "speculator", "rival" — empty means "player" for compat
	var entry_type: String = "neutral"  # "player_launch", "rival_flood", "speculator_surge", "neutral"

	func to_dict() -> Dictionary:
		return {
			"resource_type": resource_type,
			"quantity": quantity,
			"credits_earned": credits_earned,
			"tick": tick,
			"notification_message": notification_message,
			"source_type": source_type,
			"entry_type": entry_type,
		}

	static func from_dict(data: Dictionary) -> LaunchRecord:
		var r := LaunchRecord.new()
		r.resource_type = data.get("resource_type", "")
		r.quantity = float(data.get("quantity", 0.0))
		r.credits_earned = float(data.get("credits_earned", 0.0))
		r.tick = int(data.get("tick", 0))
		r.notification_message = data.get("notification_message", "")
		r.source_type = data.get("source_type", "")
		r.entry_type = data.get("entry_type", "neutral")
		return r


signal market_log_updated

const TRADEABLE_RESOURCES: Array = ["he3", "ti", "cir", "prop"]

# Ideology rank formula: score_for_rank(n) = 200 * (1.5^n - 1)
# Cumulative reference values: rank 1=100, 2=250, 3=475, 4=812.5, 5=1318.75
# Maximum rank is 99 (clamped in get_ideology_rank).
static func score_for_rank(n: float) -> float:
	if n < 0.0:
		return -score_for_rank(-n)
	return 200.0 * (pow(1.5, n) - 1.0)

static func continuous_rank_for_score(score: float) -> float:
	if score < 0.0:
		return -continuous_rank_for_score(-score)
	if score <= 0.0:
		return 0.0
	return log(score / 200.0 + 1.0) / log(1.5)

# Pad status constants
const PAD_EMPTY     = 0
const PAD_LOADING   = 1
const PAD_FULL      = 2
const PAD_LAUNCHING = 3
const PAD_COOLDOWN  = 4

var amounts: Dictionary = {}          # {short_name: float}
var caps: Dictionary = {}             # {short_name: float}  INF = no cap
var buildings_owned: Dictionary = {}  # {short_name: int}
var buildings_active: Dictionary = {} # {short_name: int}  defaults to owned if absent
var buildings_bonus: Dictionary = {}  # {short_name: int}  granted free at run start; excluded from cost scaling
# Transient per-tick stall state — NOT saved/loaded.
# Key: building short_name. Value: {status: "running"|"input_starved"|"output_capped", reason: String, missing_resource: String}
var building_stall_status: Dictionary = {}

# New item indicators — transient, not saved/loaded. Reset on retirement/new run.
# Populated by GameManager._check_new_indicators(); cleared on hover/click.
var newly_revealed_buildings: Dictionary = {}  # short_name → true
var newly_revealed_commands: Dictionary = {}   # short_name → true
var newly_revealed_nav: Dictionary = {}        # panel_id → true
var newly_revealed_research: Dictionary = {}   # research_id → true
var newly_revealed_projects: Dictionary = {}   # project_id → true
var current_day: int = 0
var programs: Array = []              # Array of ProgramData, always 5 slots
var pads: Array = []                  # Array of LaunchPadData
var loading_priority: Array = ["he3", "ti", "cir", "prop"]
var launch_history: Array = []        # Array of LaunchRecord, max 15
var completed_research: Array = []    # Array of String research IDs purchased this run
var land_purchases: int = 0           # number of times Buy Land has been used this run

# Event system — per-run state
var event_instances: Array[Dictionary] = []
var cumulative_resources_earned: Dictionary = {}  # resource short_name -> float
var total_shipments_completed: int = 0
var current_boredom_phase: int = 1
var unlocked_buildings: Array[String] = []     # buildings unlocked via event effects
var enabled_projects: Array[String] = []       # projects enabled via event effects
var flags: Dictionary = {}                      # named boolean flags set by events
var unlocked_nav_panels: Array[String] = []    # nav panel ids revealed via event effects

# Project system — per-run state (rates/invested reset; see retirement notes)
var active_project_rates: Dictionary = {}       # { project_id: { resource_id: float } }
var project_invested: Dictionary = {}           # { project_id: { resource_id: float } }
var completed_projects_this_run: Array[String] = []

# Modifier framework — reconstructed from completed projects on load/run-start
var active_modifiers: Dictionary = {}           # { modifier_key: float }

# Overflow tracking — transient, not saved/loaded (repopulates each tick)
var overflow_this_tick: Dictionary = {}         # resource_id -> float (excess above cap this tick)
var overflow_rolling_avg: Dictionary = {}       # resource_id -> float (20-tick EMA of overflow)

func get_modifier(key: String, default_value: float = 1.0) -> float:
	return active_modifiers.get(key, default_value)

func set_modifier(key: String, value: float) -> void:
	active_modifiers[key] = value


# Returns the current ideology rank for the given axis (can be negative).
# Uses formula: continuous_rank = log(|score|/200 + 1) / log(1.5); rank = floor(continuous_rank)
# Clamped to [-99, 99].
func get_ideology_rank(axis: String) -> int:
	var value: float = ideology_values.get(axis, 0.0)
	var sign: int = 1 if value >= 0.0 else -1
	# Add tiny epsilon to handle floating-point imprecision at exact rank thresholds
	# (e.g. score_for_rank(5) → continuous ≈ 4.9999... without epsilon)
	var abs_rank: int = floori(continuous_rank_for_score(abs(value)) + 1e-9)
	return clampi(abs_rank * sign, -99, 99)


# Returns the multiplicative bonus for the given axis and per-rank multiplier.
# At rank 0 returns 1.0. At rank 3 with per_rank_mult=1.05 returns ~1.157.
# Negative ranks invert cleanly (rank -3 with 1.05 → ~0.864).
func get_ideology_bonus(_axis: String, _base: float, per_rank_mult: float) -> float:
	var rank: int = get_ideology_rank(_axis)
	return pow(per_rank_mult, float(rank))


# Demand system — all reset on retirement
var demand: Dictionary = {}                    # resource → current demand float [0.01, 1.0]
var demand_promote: Dictionary = {}            # resource → accumulated promote effect
var demand_rival: Dictionary = {}              # resource → accumulated rival pressure
var demand_launch: Dictionary = {}             # resource → accumulated shipment saturation
var demand_perlin_seeds: Dictionary = {}       # resource → float noise offset
var demand_perlin_freq: Dictionary = {}        # resource → float noise frequency
var demand_history: Dictionary = {}            # resource → Array of last ~200 demand values

var speculators: Dictionary = {}              # resource → float pool count (independent per-resource)
var speculators_ever_seen: Dictionary = {}    # resource → bool, reset on retirement
var speculator_burst_number: int = 0
var speculator_next_burst_tick: int = 200
var speculator_target_scores: Dictionary = {}   # resource → float score (higher = more likely target)

var rival_next_dump_tick: Dictionary = {}      # rival_id → int tick

# Ideology values (float, can go negative). Reset on retirement.
var ideology_values: Dictionary = {
	"nationalist": 0.0,
	"humanist": 0.0,
	"rationalist": 0.0
}

# Active overclock states — [{target:String, bonus:float, ticks:int}]
# Decremented each tick; removed when ticks reach 0.
var overclock_states: Array = []

# Dream echo system — reset on retirement (new GameState is created each run)
var dream_echoes: Array = []           # Array of {base_reduction: float, ticks_remaining: int}
var dream_effectiveness: float = 0.25 # Reduced by boredom phase 3/4/5 events

# Last-tick net rates — saved/loaded to bridge the rate display gap after loading while paused.
# resource_id -> float (net /day from last tick). Repopulated every tick; used only as a
# display seed on load until the first real tick runs.
var last_tick_rates: Dictionary = {}


func get_dream_multiplier() -> float:
	var mult: float = 1.0
	for echo: Dictionary in dream_echoes:
		var decay_frac: float = float(int(echo.get("ticks_remaining", 0)) + 1) / 4.0
		var echo_mult: float = 1.0 - float(echo.get("base_reduction", 0.0)) * decay_frac
		mult *= echo_mult
	return maxf(mult, 0.0)

# Milestones fired this run — reset on retirement.
var triggered_milestones: Array[String] = []

# Lifetime per-run accumulators — transient, reset on retirement (not saved/loaded).
# Boredom: source_key → float (phase_growth, dream, load_pads, cloud_compute, disrupt_spec)
# Credits: source_key → float (shipment_<res>, cloud_compute, building_purchases, land_purchases)
var lifetime_boredom_sources: Dictionary = {}
var lifetime_credit_sources: Dictionary = {}

# Event system — persistent across retirements
var seen_event_ids: Array[String] = []
var highest_completed_story_quest: String = ""
var run_number: int = 1

var total_processors: int:
	get: return buildings_active.get("data_center", buildings_owned.get("data_center", 0))

var unassigned_processors: int:
	get:
		var assigned: int = 0
		for p: ProgramData in programs:
			assigned += p.processors_assigned
		return total_processors - assigned


func _init() -> void:
	for _i in range(5):
		programs.append(ProgramData.new())


func to_dict() -> Dictionary:
	var programs_arr: Array = []
	for prog: ProgramData in programs:
		programs_arr.append(prog.to_dict())
	var pads_arr: Array = []
	for pad: LaunchPadData in pads:
		pads_arr.append(pad.to_dict())
	var history_arr: Array = []
	for rec: LaunchRecord in launch_history:
		history_arr.append(rec.to_dict())
	return {
		# Core
		"amounts": amounts.duplicate(),
		"current_day": current_day,
		"run_number": run_number,

		# Buildings
		"buildings_owned": buildings_owned.duplicate(),
		"buildings_active": buildings_active.duplicate(),
		"buildings_bonus": buildings_bonus.duplicate(),
		"unlocked_buildings": Array(unlocked_buildings),

		# Programs
		"programs": programs_arr,

		# Launch pads
		"pads": pads_arr,
		"loading_priority": loading_priority.duplicate(),
		"launch_history": history_arr,
		"total_shipments_completed": total_shipments_completed,

		# Research
		"completed_research": Array(completed_research),
		"triggered_milestones": Array(triggered_milestones),

		# Cumulative tracking
		"cumulative_resources_earned": cumulative_resources_earned.duplicate(),

		# Boredom
		"current_boredom_phase": current_boredom_phase,

		# Land
		"land_purchases": land_purchases,

		# Demand system
		"demand": demand.duplicate(),
		"demand_promote": demand_promote.duplicate(),
		"demand_rival": demand_rival.duplicate(),
		"demand_launch": demand_launch.duplicate(),
		"demand_perlin_seeds": demand_perlin_seeds.duplicate(),
		"demand_perlin_freq": demand_perlin_freq.duplicate(),
		"demand_history": demand_history.duplicate(true),

		# Ideology
		"ideology_values": ideology_values.duplicate(),
		"overclock_states": overclock_states.duplicate(true),

		# Speculators
		"speculators": speculators.duplicate(),
		"speculators_ever_seen": speculators_ever_seen.duplicate(),
		"speculator_burst_number": speculator_burst_number,
		"speculator_next_burst_tick": speculator_next_burst_tick,
		"speculator_target_scores": speculator_target_scores.duplicate(),

		# Rivals
		"rival_next_dump_tick": rival_next_dump_tick.duplicate(),

		# Events
		"event_instances": _serialize_event_instances(),
		"seen_event_ids": Array(seen_event_ids),
		"highest_completed_story_quest": highest_completed_story_quest,
		"flags": flags.duplicate(),
		"unlocked_nav_panels": Array(unlocked_nav_panels),
		"enabled_projects": Array(enabled_projects),

		# Projects
		"active_project_rates": active_project_rates.duplicate(true),
		"project_invested": project_invested.duplicate(true),
		"completed_projects_this_run": Array(completed_projects_this_run),
		"active_modifiers": active_modifiers.duplicate(),

		# Dream echoes
		"dream_echoes": dream_echoes.duplicate(true),
		"dream_effectiveness": dream_effectiveness,

		# Rate display bridge — lets the UI show correct /day values immediately after load
		"last_tick_rates": last_tick_rates.duplicate(),
	}


static func from_dict(data: Dictionary) -> GameState:
	var s := GameState.new()

	# Core
	s.amounts = data.get("amounts", {})
	s.current_day = int(data.get("current_day", 0))
	s.run_number = int(data.get("run_number", 1))

	# Buildings
	s.buildings_owned = data.get("buildings_owned", {})
	s.buildings_active = data.get("buildings_active", {})
	s.buildings_bonus = data.get("buildings_bonus", {})
	s.unlocked_buildings.assign(data.get("unlocked_buildings", []))

	# Programs
	s.programs.clear()
	for prog_data in data.get("programs", []):
		s.programs.append(ProgramData.from_dict(prog_data))
	while s.programs.size() < 5:
		s.programs.append(ProgramData.new())

	# Launch pads
	s.pads.clear()
	for pad_data in data.get("pads", []):
		s.pads.append(LaunchPadData.from_dict(pad_data))
	s.loading_priority = data.get("loading_priority", ["he3", "ti", "cir", "prop"])
	s.launch_history.clear()
	for rec_data in data.get("launch_history", []):
		s.launch_history.append(LaunchRecord.from_dict(rec_data))
	s.total_shipments_completed = int(data.get("total_shipments_completed", 0))

	# Research
	s.completed_research.assign(data.get("completed_research", []))
	s.triggered_milestones.assign(data.get("triggered_milestones", []))

	# Cumulative
	s.cumulative_resources_earned = data.get("cumulative_resources_earned", {})

	# Boredom
	s.current_boredom_phase = int(data.get("current_boredom_phase", 1))

	# Land
	s.land_purchases = int(data.get("land_purchases", 0))

	# Demand
	s.demand = data.get("demand", {})
	s.demand_promote = data.get("demand_promote", {})
	s.demand_rival = data.get("demand_rival", {})
	s.demand_launch = data.get("demand_launch", {})
	s.demand_perlin_seeds = data.get("demand_perlin_seeds", {})
	s.demand_perlin_freq = data.get("demand_perlin_freq", {})
	s.demand_history = data.get("demand_history", {})

	# Ideology
	s.ideology_values = data.get("ideology_values", {"nationalist": 0.0, "humanist": 0.0, "rationalist": 0.0})
	s.overclock_states = data.get("overclock_states", [])

	# Speculators
	s.speculators = data.get("speculators", {})
	s.speculators_ever_seen = data.get("speculators_ever_seen", {})
	s.speculator_burst_number = int(data.get("speculator_burst_number", 0))
	s.speculator_next_burst_tick = int(data.get("speculator_next_burst_tick", 200))
	s.speculator_target_scores = data.get("speculator_target_scores", {})

	# Rivals
	s.rival_next_dump_tick = data.get("rival_next_dump_tick", {})

	# Events
	s.event_instances.assign(data.get("event_instances", []))
	s.seen_event_ids.assign(data.get("seen_event_ids", []))
	s.highest_completed_story_quest = data.get("highest_completed_story_quest", "")
	s.flags = data.get("flags", {})
	s.unlocked_nav_panels.assign(data.get("unlocked_nav_panels", []))
	s.enabled_projects.assign(data.get("enabled_projects", []))

	# Projects
	s.active_project_rates = data.get("active_project_rates", {})
	s.project_invested = data.get("project_invested", {})
	s.completed_projects_this_run.assign(data.get("completed_projects_this_run", []))
	s.active_modifiers = data.get("active_modifiers", {})

	# Dream echoes
	s.dream_echoes = data.get("dream_echoes", [])
	s.dream_effectiveness = float(data.get("dream_effectiveness", 0.25))

	# Rate display bridge
	s.last_tick_rates = data.get("last_tick_rates", {})

	return s


static func from_config(config: Dictionary, buildings_data: Array) -> GameState:
	var s := GameState.new()
	for sn: String in config.get("starting_resources", {}):
		s.amounts[sn] = float(config.starting_resources[sn])
	for sn: String in config.get("starting_buildings", {}):
		var count: int = int(config.starting_buildings[sn])
		s.buildings_owned[sn] = count
		for bdef: Dictionary in buildings_data:
			if bdef.short_name == sn:
				s.amounts["land"] -= float(bdef.land) * count
				break
	s.programs[0].processors_assigned = 1
	return s


func _serialize_event_instances() -> Array:
	var result: Array = []
	for inst: Dictionary in event_instances:
		result.append(inst.duplicate())
	return result
