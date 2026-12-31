try IncludeScript("server_debug_draw.nut") catch (_) {}

::CONST <- getconsttable()
::ROOT <- getroottable()
if (!("ConstantNamingConvention" in ROOT))
{
	foreach (enum_table in Constants)
	{
		foreach (name, value in enum_table)
		{
			if (value == null)
				value = 0

			CONST[name] <- value
			ROOT[name] <- value
		}
	}
}

const CHAN_WEAPON = 1
const MASK_ALL = -1
const MASK_OPAQUE = 0x4081
const MASK_SHOT = 0x46004003
const MAX_COORD_FLOAT = 16384.0
const NO_MISSION = 0
const SF_BEAM_STARTON = 0x1
const SF_TRIGGER_ALLOW_CLIENTS = 0x1
const TICK_INTERVAL = 0.015
::CONTENTS_REDTEAM <- CONTENTS_TEAM1

const FLT_MIN = 1.175494e-38
const INT32_MIN = -2147483648
::ATTRIBUTE_NOT_FOUND <- -444.4

PrecacheModel("sprites/laserbeam.vmt")
PrecacheScriptSound("Cart.Explode")
PrecacheScriptSound("TFPlayer.FlameOut")

::TestMainAttack_TempSpawnWarn <- false
// script TestMainAttack("ShotgunAttackNuke")
::TestMainAttack <- function(main_attack_name)
{
	local goliath = null

	for (local i = MaxClients().tointeger(); i > 0; i--)
	{
		local player = PlayerInstanceFromIndex(i)
		if (!player)
			continue

		if (!player.IsBotOfType(TF_BOT_TYPE))
			continue

		if (!player.IsAlive())
			continue

		if (player.HasBotTag("bot_goliath"))
		{
			goliath = player
			break
		}
	}

	if (!goliath)
	{
		printl("Could not find bot_goliath.")
		return
	}

	local base_ai = goliath.GetScriptScope().MyBaseAI
	if (base_ai.CurrentMainAttack)
	{
		printl("Goliath is already executing a main attack.")
		return
	}

	if (!(main_attack_name in GoliathAI))
	{
		printf("Could not find main attack by name of \"%s\".\n", main_attack_name)
		return
	}

	local function baseof(derived_class, base_class)
	{
		for (local current_base = derived_class; current_base = current_base.getbase();)
			if (current_base == base_class)
				return true
		return false
	}

	local main_attack_class = GoliathAI[main_attack_name]
	if (!baseof(main_attack_class, GoliathAI.MainAttack))
	{
		printf("GoliathAI.%s is not a derived class of GoliathAI.MainAttack.\n", main_attack_name)
		return
	}

	printf("Performing main attack \"%s\"...\n", main_attack_name)
	if (!TestMainAttack_TempSpawnWarn && "USE_TEMP_SPAWN" in Termination && Termination.USE_TEMP_SPAWN)
	{
		TestMainAttack_TempSpawnWarn = true
		printl("Warning: Goliath is in a temporary spawn location, some AI routines may not function as expected.")
	}

	base_ai.DoMainAttack(main_attack_class)
}

::GoliathAI <-
{
	function NormExpInterp(A, B, f)
	{
		// 1.0 / (E - 1.0) = 0.581976712
		return A + (B - A) * (exp(f) - 1.0) * 0.581976712
	}

	function GetEulerAnglesBetween(vec_a, vec_b)
	{
		local delta = vec_b - vec_a
		return QAngle(
			atan2(-delta.z, delta.Length2D()) * RAD2DEG,
			atan2(delta.y, delta.x) * RAD2DEG
		)
	}

	function CheckBotTags(bot)
	{
		if (bot.HasBotTag("bot_goliath"))
			BaseAI(bot)
	}

	function OnGameEvent_player_spawn(params)
	{
		local bot = GetPlayerFromUserID(params.userid)
		if (!bot.IsBotOfType(TF_BOT_TYPE))
			return

		EntFireByHandle(bot, "RunScriptCode", "GoliathAI.CheckBotTags(self)", -1.0, null, null)
	}

	function OnGameEvent_mvm_reset_stats(_)
	{
		delete ::GoliathAI
	}

	ThinkInfo = class
	{
		Func = null
		NextThink = -1.0
	}

	// Add a Think context to an entity. Only one think may exist per context identifier.
	//  Think functions can return a null value to remove themselves.
	function AddContextThink(ent, func, identifier, delay = -1.0)
	{
		local scope = ent.GetScriptScope()

		if (!("ThinkTable" in scope))
		{
			scope.ThinkTable <- {}
			scope.ProcessThinks <- ProcessContextThinks
			AddThinkToEnt(ent, "ProcessThinks")
		}

		if (delay == -1.0)
		{
			delay = func.call(ent)
			if (delay == null)
				return
		}
		scope.ThinkTable[identifier] <- ThinkInfo() {Func = func, NextThink = Time() + delay}
	}

	function ProcessContextThinks()
	{
		local now = Time()
		foreach (identifier, info in ThinkTable)
		{
			if (now < info.NextThink)
				continue

			local delay = info.Func.call(self)
			if (delay == null)
			{
				GoliathAI.RemoveContextThink(self, identifier)
				continue
			}

			// Round next think to nearest tick.
			local delta = TICK_INTERVAL - delay
			if (delta < 0.0 || delta > TICK_INTERVAL)
				info.NextThink = now + delay
			else
				info.NextThink += delay
		}

		return -1.0
	}

	function RemoveContextThink(ent, identifier)
	{
		local scope = ent.GetScriptScope()
		delete scope.ThinkTable[identifier]
		if (scope.ThinkTable.len() == 0)
			RemoveAllContextThinks(ent)
	}

	function RemoveAllContextThinks(ent)
	{
		local scope = ent.GetScriptScope()
		delete scope.ThinkTable
		delete scope.ProcessThinks
		AddThinkToEnt(ent, null)
		NetProps.SetPropString(ent, "m_iszScriptThinkFunction", "")
	}
}
__CollectGameEventCallbacks(GoliathAI)

const WEAPON_STANDARD_ROCKET = 0

class GoliathAI.ShoulderRockets
{
	WeaponMimic = null
	RocketOwner = null
	ShootEnt = null // TODO: Can this be attached with logic_measure_movement?

	MimicParams = null
	StoredParams = null

	// "Weapon_RPG.Single"
	// "Weapon_RPG.SingleCrit"

	/*
	MimicParamsExample =
	{
		ModelOverride = "",
		Speed = 1200.0,
		Damage = 90.0,
		Crits = false,
		FireDelay = 0.25
	}
	*/

	constructor(player, shoot_ent)
	{
		RocketOwner = player
		ShootEnt = shoot_ent

		WeaponMimic = Entities.CreateByClassname("tf_point_weapon_mimic")
		NetProps.SetPropBool(WeaponMimic, "m_bForcePurgeFixedupStrings", true)
		WeaponMimic.KeyValueFromInt("WeaponType", WEAPON_STANDARD_ROCKET)
		WeaponMimic.SetAbsAngles(shoot_ent.GetAbsAngles())

		WeaponMimic.ValidateScriptScope()
		WeaponMimic.GetScriptScope().PassiveFireThink <- PassiveFireThink
		AddThinkToEnt(WeaponMimic, "PassiveFireThink")

		SlowFire()
	}

	function SlowFire()
	{
		MimicParams =
		{
			ModelOverride = "",
			Speed = 1200.0,
			Damage = 90,
			Crits = false,
			FireDelay = 0.8
		}
		ApplyMimicParams()
	}

	function ApplyMimicParams()
	{
		// KV params.
		WeaponMimic.KeyValueFromString("ModelOverride", MimicParams.ModelOverride)
		WeaponMimic.KeyValueFromFloat("SpeedMin", MimicParams.Speed)
		WeaponMimic.KeyValueFromFloat("SpeedMax", MimicParams.Speed)
		WeaponMimic.KeyValueFromFloat("Damage", MimicParams.Damage)
		WeaponMimic.KeyValueFromFloat("Crits", MimicParams.Crits)

		// Homing params.
		// TODO
	}

	function FireRocket()
	{
		//DispatchParticleEffect("rocketbackblast", WeaponMimic.GetOrigin(), WeaponMimic.GetForwardVector())

		WeaponMimic.AcceptInput("FireOnce", "", null, null)

		local rocket = null
		while (rocket = Entities.FindByClassname(rocket, "tf_projectile_rocket"))
		{
			NetProps.SetPropBool(rocket, "m_bForcePurgeFixedupStrings", true)
			if (rocket.GetScriptScope())
				continue

			if (rocket.GetOwner() != WeaponMimic)
				continue

			break
		}

		Assert(rocket && Rocket.GetOwner() == WeaponMimic)

		rocket.SetOwner(RocketOwner)
		NetProps.SetPropEntity(rocket, "m_hLauncher", RocketOwner)
		NetProps.SetPropEntity(rocket, "m_hOriginalLauncher", RocketOwner)
	}

	function PassiveFireThink()
	{
		return MimicParams.FireDelay
	}
}

class GoliathAI.MainAttack
{
	Goliath = null
	BaseAI = null
	Weapon = null

	EndCallbacks = null

	static WEAPON_COUNT = 3

	AttackCooldown = 3.0 // TODO: Intended to be seconds to wait before selecting the next MainAttack.

	constructor(bot, base_ai)
	{
		Goliath = bot
		BaseAI = base_ai
		EndCallbacks = []
	}

	function Start()
	{
		if (Weapon)
		{
			BaseAI.SwitchWeapon(Weapon)
			GoliathAI.AddContextThink(Goliath, AwaitWeaponReadyThink.bindenv(this), "AwaitWeaponReady")
		}
	}

	function AwaitWeaponReadyThink()
	{
		if (Goliath.GetActiveWeapon() != Weapon)
			return -1.0

		if (NetProps.GetPropFloat(Weapon, "m_flNextPrimaryAttack") > Time())
			return -1.0

		if (!WeaponHasAmmo(Weapon))
			return -1.0

		Fire()

		return null
	}

	function Fire()
	{
		Weapon.PrimaryAttack()
		End()
	}

	function AddEndCallback(func)
	{
		EndCallbacks.push(func)
	}

	function End()
	{
		foreach (func in EndCallbacks)
			func()
	}

	function GiveWeapon(classname, def_idx)
	{
		// TODO
	}

	function WithAttributes(item, attributes, func)
	{
		local original_values = array(attributes.len())
		foreach (i, attrib_info in attributes)
		{
			local attribute = attrib_info[0]
			local value = attrib_info[1]

			original_values[i] = item.GetAttribute(attribute, ATTRIBUTE_NOT_FOUND)
			if (value == null)
				item.RemoveAttribute(attribute)
			else
				item.AddAttribute(attribute, value, 0.0)
		}

		func()

		foreach (i, attrib_info in attributes)
		{
			local attribute = attrib_info[0]
			local original_value = original_values[i]

			if (original_value == ATTRIBUTE_NOT_FOUND)
				item.RemoveAttribute(attribute)
			else
				item.AddAttribute(attribute, original_value, 0.0)
		}
	}

	function WithAttribute(item, attribute, value, func)
	{
		local original_value = item.GetAttribute(attribute, ATTRIBUTE_NOT_FOUND)

		if (value == null)
			item.RemoveAttribute(attribute)
		else
			item.AddAttribute(attribute, value, 0.0)

		func()

		if (original_value == ATTRIBUTE_NOT_FOUND)
			item.RemoveAttribute(attribute)
		else
			item.AddAttribute(attribute, original_value, 0.0)
	}

	function WeaponHasAmmo(weapon)
	{
		local ammo_type = weapon.GetPrimaryAmmoType()
		if (ammo_type == -1)
			// Weapon doesn't use ammo (melee or similar).
			return true

		if (weapon.Clip1() > 0)
			return true

		if (NetProps.GetPropIntArray(Goliath, "m_iAmmo", ammo_type))
			return true

		return false
	}

	function GetWeaponByClassname(classname)
	{
		local is_matching_weapon = @(weapon) weapon.GetClassname() != classname
		if (classname[-1] == '*')
		{
			// Allow trailing wildcards.
			classname = classname.slice(0, -1)
			is_matching_weapon = @(weapon) startswith(weapon.GetClassname(), classname)
		}

		for (local i = 0; i < WEAPON_COUNT; i++)
		{
			local weapon = NetProps.GetPropEntityArray(Goliath, "m_hMyWeapons", i)
			if (!weapon)
				continue

			NetProps.SetPropBool(weapon, "m_bForcePurgeFixedupStrings", true)

			if (!is_matching_weapon(weapon))
				continue

			return weapon
		}

		throw format("MainAttack.GetWeaponByClassname(): Goliath does not have a \"%s\" equipped.", classname)
	}
}

class GoliathAI.ShotgunAttackAbstract extends GoliathAI.MainAttack
{
	constructor(bot, base_ai)
	{
		base.constructor(bot, base_ai)
		Weapon = GetWeaponByClassname("tf_weapon_shotgun*")
	}

	function GetAimTargetPosition()
	{
		// CONTENTS_REDTEAM is not respected against shields because CTFPlayer::FireBullet
		//  doesn't use it, CTraceFilterIgnoreFriendlyCombatItems is used for hitscan
		//  (which we can't use because TraceLineEx doesn't support filters).
		// So just make all the armour pieces nonsolid and revert.
		local goliath_scope = Goliath.GetScriptScope()

		foreach (piece in goliath_scope.BreakableArmourPieces)
			piece.Collision.AddSolidFlags(FSOLID_NOT_SOLID)
		foreach (piece in goliath_scope.IndestructibleCollision)
			piece.Collision.AddSolidFlags(FSOLID_NOT_SOLID)

		local trace =
		{
			start = Goliath.EyePosition(),
			end = Goliath.EyePosition() + (Goliath.EyeAngles().Forward() * MAX_COORD_FLOAT),
			mask = MASK_SHOT|CONTENTS_REDTEAM
		}
		TraceLineEx(trace)

		foreach (piece in goliath_scope.BreakableArmourPieces)
			piece.Collision.RemoveSolidFlags(FSOLID_NOT_SOLID)
		foreach (piece in goliath_scope.IndestructibleCollision)
			piece.Collision.RemoveSolidFlags(FSOLID_NOT_SOLID)

		if (trace.hit)
			return trace.endpos

		// Not throwing an error here because this is technically possible so we need to always
		//  handle it.
		// TODO: We don't always handle it!
		printl("GetAimTargetPosition(): Could not find trace end position.")
		return null
	}
}

class GoliathAI.ShotgunAttackNuke extends GoliathAI.ShotgunAttackAbstract
{
	function Fire()
	{
		WithAttribute(Weapon, "override projectile type", -1, function()
		{
			Weapon.PrimaryAttack()
		})

		// TODO: Effects here are placeholder.
		//       They should be handled in a separate "configuration" file so the mission
		//       makers can modify the effects quicker in prototyping?
		EmitSoundEx(
		{
			sound_name = "Cart.Explode",
			entity = Weapon,
			sound_level = 255,
			channel = CHAN_WEAPON,
			filter_type = RECIPIENT_FILTER_GLOBAL
		})

		PointExplosion(PointExplosionInfo()
		{
			origin = GetAimTargetPosition(),
			angles = QAngle(-90.0, 0.0, 0.0),
			particle = "hightower_explosion",
			radius = 400.0
		})

		End()
	}

	PointExplosionInfo = class
	{
		origin = null
		angles = null
		sound = "BaseExplosionEffect.Sound"
		particle = "ExplosionCore_wall"
		damage = 90.0
		radius = 146.0
	}

	// TODO: Add explosion kill icon.
	function PointExplosion(info)
	{
		local bomb = Entities.CreateByClassname("tf_generic_bomb")
		NetProps.SetPropBool(bomb, "m_bForcePurgeFixedupStrings", true)

		bomb.SetAbsOrigin(info.origin)
		bomb.KeyValueFromString("sound", info.sound)
		bomb.KeyValueFromString("explode_particle", info.particle)
		bomb.KeyValueFromFloat("damage", info.damage)
		bomb.KeyValueFromFloat("radius", info.radius)

		if (info.angles)
			bomb.SetAbsAngles(info.angles)

		bomb.DispatchSpawn()

		bomb.SetHealth(1)
		bomb.TakeDamage(1.0, DMG_GENERIC, Goliath)
	}
}

class GoliathAI.ShotgunAttackNapalm extends GoliathAI.ShotgunAttackAbstract
{
	function Fire()
	{
		WithAttribute(Weapon, "override projectile type", -1, function()
		{
			Weapon.PrimaryAttack()
		})

		// TODO: Effects here are placeholder.
		EmitSoundEx(
		{
			sound_name = "Cart.Explode",
			entity = Weapon,
			sound_level = 255,
			channel = CHAN_WEAPON,
			filter_type = RECIPIENT_FILTER_GLOBAL
		})

		local aim_target_position = GetAimTargetPosition()
		local trace =
		{
			start = aim_target_position,
			end = aim_target_position - Vector(0.0, 0.0, 5.0),
			mask = CONTENTS_WATER|CONTENTS_SLIME
		}
		TraceLineEx(trace)

		if (trace.hit)
		{
			// Napalm landed in water, don't do anything.
			// TODO: Some kind of smoke effect seems appropriate.
			EmitSoundEx(
			{
				sound_name = "TFPlayer.FlameOut",
				origin = aim_target_position,
				sound_level = 255,
				filter_type = RECIPIENT_FILTER_GLOBAL
			})
		}
		else
		{
			Napalm(NapalmInfo()
			{
				origin = GetAimTargetPosition()
				debug_draw_trigger = true
			})
		}

		End()
	}

	NapalmInfo = class
	{
		origin = null
		damage_percent_per_second = 0.0
		burn_duration = 7.5
		linger_duration = 10.0
		debug_draw_trigger = false
	}

	static PARTICLE_FADEOUT_TIME = 1.2

	function Napalm(info)
	{
		local trigger = Entities.CreateByClassname("trigger_ignite")
		NetProps.SetPropBool(trigger, "m_bForcePurgeFixedupStrings", true)

		trigger.SetAbsOrigin(info.origin)
		local angles = Goliath.EyeAngles() {x = 0.0}
		angles.y += 90.0
		trigger.SetAbsAngles(angles)

		trigger.DispatchSpawn()
		trigger.SetSize(Vector(-400.0, -400.0, -50.0), Vector(400.0, 400.0, 300.0))
		trigger.SetSolid(SOLID_OBB)

		// TODO: Disintegrate on kill?
		// TODO: Disintegration kill icon?
		trigger.KeyValueFromFloat("damage_percent_per_second", info.damage_percent_per_second)
		trigger.KeyValueFromFloat("burn_duration", info.burn_duration)
		trigger.KeyValueFromInt("spawnflags", SF_TRIGGER_ALLOW_CLIENTS)

		if (info.debug_draw_trigger)
			DebugDraw.Trigger(trigger, 255, 0, 0, info.linger_duration)

		EntFireByHandle(trigger, "Kill", "", info.linger_duration, null, null)

		local particle = SpawnEntityFromTable("info_particle_system",
		{
			origin = info.origin,
			angles = angles, // TODO: This might not be the ideal orientation, haven't checked.
			effect_name = "base_destroyed_smoke_doomsday",
			start_active = true
		})
		NetProps.SetPropBool(particle, "m_bForcePurgeFixedupStrings", true)
		EntFireByHandle(particle, "Stop", "", info.linger_duration - PARTICLE_FADEOUT_TIME, null, null)
		EntFireByHandle(particle, "Kill", "", info.linger_duration, null, null)
	}
}

class GoliathAI.ShotgunAttackRailgun extends GoliathAI.ShotgunAttackAbstract
{
	AttackCooldown = 0.0

	RailgunTarget = null
	TrackingBeam = null
	AttackStartTime = -1.0

	static MIN_TURN_RATE = 0.0
	static MAX_TURN_RATE = 180.0
	static FULL_TURN_RECP = 1.0 / 360.0
	static SHOOT_TIME = 4.0
	static SHOOT_TIME_RECP = 1.0 / 4.0
	static BEAM_COLOUR = [0, 0, 255, 255]

	function AwaitWeaponReadyThink()
	{
		if (Goliath.GetActiveWeapon() != Weapon)
			return -1.0

		if (NetProps.GetPropFloat(Weapon, "m_flNextPrimaryAttack") > Time())
			return -1.0

		if (!WeaponHasAmmo(Weapon))
			return -1.0

		local target = GetBiggestTargetableThreat()
		if (target)
		{
			AttackCooldown = base.AttackCooldown
			RailgunTarget = target
			StartRailgunAttack()
		}
		else
			End()

		return null
	}

	function GetBiggestTargetableThreat()
	{
		local threat_info = BaseAI.GetRecentDamageFromThreats()
		local top_threat = null
		local top_damage = INT32_MIN

		for (local i = MaxClients().tointeger(); i > 0; i--)
		{
			local player = PlayerInstanceFromIndex(i)
			if (!player)
				continue

			if (player.IsBotOfType(TF_BOT_TYPE))
				continue

			if (!player.IsAlive())
				continue

			if (player in threat_info)
				continue

			// Add players who have done no damage to avoid skipping the attack where possible.
			threat_info[player] <- 0
		}

		foreach (threat, recent_damage in threat_info)
		{
			if (!threat.IsPlayer())
				continue

			if (threat.IsBotOfType(TF_BOT_TYPE))
				continue

			if (!threat.IsAlive())
				continue

			if (threat.IsInvulnerable())
				continue

			if (threat.IsFullyInvisible())
				continue

			if (threat.InCond(TF_COND_DISGUISED))
				continue

			if (!BaseAI.IsLineOfSightClear(threat.GetCenter()))
				continue

			if (recent_damage > top_damage)
				top_threat = threat
		}

		return top_threat
	}

	BeamWrapper = class
	{
		Beam = null

		Colour = null
		Width = 0.0
		Start = null
		End = null

		function MakeBeam()
		{
			Beam = Entities.CreateByClassname("env_beam")
			NetProps.SetPropBool(Beam, "m_bForcePurgeFixedupStrings", true)

			Beam.SetModel("sprites/laserbeam.vmt")
			Beam.KeyValueFromInt("spawnflags", SF_BEAM_STARTON)
			Beam.AddEFlags(EFL_IN_SKYBOX)

			SetBeamWidth(Width)
			if (Colour)
				SetBeamColour(Colour)

			Beam.DispatchSpawn()

			if (Start)
				Beam.SetAbsOrigin(Start)

			if (End)
				SetBeamPoints(Start, End)
		}

		function SetEndPoint(end)
		{
			NetProps.SetPropVector(Beam, "m_vecEndPos", end)
			End = end
		}

		function SetBeamWidth(width)
		{
			NetProps.SetPropFloat(Beam, "m_fWidth", width)
			NetProps.SetPropFloat(Beam, "m_fEndWidth", width)
			Width = width
		}

		function SetBeamColour(colour)
		{
			NetProps.SetPropInt(Beam, "m_clrRender",
				colour[0] | (colour[1] << 8) | (colour[2] << 16) | (colour[3] << 24))
			Colour = colour
		}
	}

	function StartRailgunAttack()
	{
		AttackStartTime = Time()

		TrackingBeam = BeamWrapper()
		{
			Colour = BEAM_COLOUR,
			Start = Goliath.EyePosition(), // TODO: Probably is unchanging but we might need to make SetBeamPoints instead of SetEndPoint if not.
			Width = 5.0
		}
		TrackingBeam.MakeBeam()

		Goliath.SnapEyeAngles(GoliathAI.GetEulerAnglesBetween(Goliath.EyePosition(), RailgunTarget.GetCenter()))

		GoliathAI.AddContextThink(Goliath, RailgunTracking.bindenv(this), "RailgunTracking")
		GoliathAI.AddContextThink(Goliath, Fire.bindenv(this), "RailgunShoot", SHOOT_TIME)
	}

	function RailgunTracking()
	{
		local eye_pos = Goliath.EyePosition()
		local target_pos = RailgunTarget.GetCenter()

		local turn_rate = GoliathAI.NormExpInterp(MIN_TURN_RATE, MAX_TURN_RATE, (Time() - AttackStartTime) * SHOOT_TIME_RECP)

		local current_angles = Goliath.EyeAngles()
		local desired_angles = GoliathAI.GetEulerAnglesBetween(Goliath.EyePosition(), target_pos)

		local new_angles = current_angles + (desired_angles - current_angles) * (turn_rate * FULL_TURN_RECP)

		// TODO: If you can circle the bot fast enough once it accumulates a high enough turn rate,
		//        it will snap to the other direction to track you (which looks weird).
		//       Since it will be scale 35.0, this will be quite difficult to do so I don't really intend
		//        on fixing it, but if someone else knows a simple fix, be my guest.
		Goliath.SnapEyeAngles(new_angles)

		local trace =
		{
			start = eye_pos,
			end = eye_pos + (new_angles.Forward() * MAX_COORD_FLOAT),
			mask = CONTENTS_IGNORE_NODRAW_OPAQUE|MASK_OPAQUE
		}
		TraceLineEx(trace)

		if (!trace.hit)
		{
			trace.mask = MASK_ALL
			TraceLineEx(trace)
		}

		TrackingBeam.SetEndPoint(trace.endpos)

		return -1.0
	}

	function Fire()
	{
		GoliathAI.RemoveContextThink(Goliath, "RailgunTracking")
		TrackingBeam.Beam.Destroy()

		WithAttributes(Weapon,
		[
			["bullets per shot bonus", 0.1],
			["weapon spread bonus", 0.0],
			["projectile penetration", 10],
			["damage bonus", 999999.9]
		], function()
		{
			Weapon.PrimaryAttack()
		})

		// TODO: Effects here are placeholder.
		EmitSoundEx(
		{
			sound_name = "Cart.Explode",
			entity = Weapon,
			sound_level = 255,
			channel = CHAN_WEAPON,
			filter_type = RECIPIENT_FILTER_GLOBAL
		})

		End()

		return null
	}
}

class GoliathAI.BaseAI
{
	Goliath = null
	CurrentMainAttack = null // Active attack instance.

	// Passive attacks (I think shoulder rockets are the only ones).
	ShoulderRockets = null

	DamageReceivedRememberFor = 4.0
	DamageReceivedHistory = null // TODO: Write a deque container or something for this? Valve just uses a CUtlVector so maybe it's okay.

	constructor(bot)
	{
		Goliath = bot

		DisableNextbot()

		DamageReceivedHistory = []
		GoliathAI.AddContextThink(Goliath, ForgetOldDamageInstances.bindenv(this), "ForgetOldDamageInstances")

		// TODO: Should write some kind of util that can collect game events from class instances.
		local scope = Goliath.GetScriptScope()
		scope.MyBaseAI <- this
		scope.MyBaseAIEvents <- {}
		scope.MyBaseAIEvents.OnGameEvent_player_death <- player_death.bindenv(this)
		scope.MyBaseAIEvents.OnGameEvent_mvm_reset_stats <- mvm_reset_stats.bindenv(this)
		scope.MyBaseAIEvents.OnGameEvent_player_hurt <- player_hurt.bindenv(this)
		__CollectGameEventCallbacks(scope.MyBaseAIEvents)
	}

	// Do some logic with an attribute set, then revert it.
	function WithAttribute(attribute, value, func)
	{
		local original_value = Goliath.GetCustomAttribute(attribute, ATTRIBUTE_NOT_FOUND)

		if (value == null)
			Goliath.RemoveCustomAttribute(attribute)
		else
			Goliath.AddCustomAttribute(attribute, value, 0.0)

		func()

		if (original_value == ATTRIBUTE_NOT_FOUND)
			Goliath.RemoveCustomAttribute(attribute)
		else
			Goliath.AddCustomAttribute(attribute, original_value, 0.0)
	}

	function DoMainAttack(attack_class)
	{
		CurrentMainAttack = attack_class(Goliath, this)

		CurrentMainAttack.AddEndCallback(function() {CurrentMainAttack = null}.bindenv(this))
		CurrentMainAttack.Start()
	}

	function SwitchWeapon(weapon)
	{
		WithAttribute("disable weapon switch", null, function()
		{
			Goliath.Weapon_Switch(weapon)
		})
	}

	function DisableNextbot()
	{
		Goliath.AddBotAttribute(IGNORE_ENEMIES|IGNORE_FLAG)
		Goliath.SetBehaviorFlag(0x7FF /* ignore all */)
		Goliath.SetMaxVisionRangeOverride(0.01)
		Goliath.AddCustomAttribute("disable weapon switch", 1.0, -1.0)
		Goliath.SetMission(NO_MISSION, true)
	}

	function Cleanup()
	{
		Goliath.ClearBehaviorFlag(0x7FF /* ignore all */)
		AddThinkToEnt(Goliath, null)
		Goliath.TerminateScriptScope()
	}

	function IsLineOfSightClear(pos)
	{
		local trace =
		{
			start = Goliath.EyePosition(),
			end = pos,
			mask = CONTENTS_IGNORE_NODRAW_OPAQUE|MASK_OPAQUE
		}
		TraceLineEx(trace)

		return !trace.hit
	}

	function GetRecentDamageFromThreats()
	{
		local threats_info_by_userid = {}
		foreach (damage_info in DamageReceivedHistory)
		{
			try
				threats_info_by_userid[damage_info.attacker] += damage_info.damageamount
			catch (_)
				threats_info_by_userid[damage_info.attacker] <- damage_info.damageamount
		}

		local threats_info_by_handle = {}
		foreach (userid, damage in threats_info_by_userid)
			threats_info_by_handle[GetPlayerFromUserID(userid)] <- damage

		return threats_info_by_handle
	}

	function ForgetOldDamageInstances()
	{
		local now = Time()
		for (local i = DamageReceivedHistory.len() - 1; i >= 0; i--)
			if (now - DamageReceivedHistory[i].time > DamageReceivedRememberFor)
				DamageReceivedHistory.remove(i)
		return 0.1
	}

	function HideActiveWeapon()
	{
		local weapon = Goliath.GetActiveWeapon()
		NetProps.SetPropBool(weapon, "m_bForcePurgeFixedupStrings", true)

		weapon.ValidateScriptScope()
		local m_fEffects_old = NetProps.GetPropInt(weapon, "m_fEffects")
		weapon.GetScriptScope().m_fEffects_old <- m_fEffects_old

		NetProps.SetPropInt(weapon, "m_fEffects", m_fEffects_old & ~(EF_BONEMERGE|EF_BONEMERGE_FASTCULL))
		weapon.SetModelScale(FLT_MIN, -1.0)
	}

	function ShowActiveWeapon()
	{
		local weapon = Goliath.GetActiveWeapon()
		NetProps.SetPropBool(weapon, "m_bForcePurgeFixedupStrings", true)

		NetProps.SetPropInt(weapon, "m_fEffects", weapon.GetScriptScope().m_fEffects_old)
		weapon.SetModelScale(1.0, -1.0)
	}

	function PlaySequence(sequence)
	{
		local id = Goliath.LookupSequence(sequence)

		if (sequence.find("right") || sequence.find("both"))
		{
			// Hide Goliath's weapon if this animation uses the right hand.
			if (id > -1)
			{
				local sequence_duration = Goliath.GetSequenceDuration(id)

				HideActiveWeapon()
				GoliathAI.AddContextThink(Goliath, ShowActiveWeapon.bindenv(this), "ShowActiveWeapon", sequence_duration)
			}
		}

		// TODO: Any non-sigmod solution would be nice!
		//       Failing that we will likely parent a wearable with the bot's model
		//        for vanilla compat.
		Goliath.AcceptInput("$PlaySequence", sequence, null, null)

		return id
	}

	function player_hurt(params)
	{
		if (GetPlayerFromUserID(params.userid) != Goliath)
			return

		params.time <- Time()
		DamageReceivedHistory.push(params)
	}

	function player_death(params)
	{
		local bot = GetPlayerFromUserID(params.userid)
		if (bot != Goliath)
			return

		Cleanup()
	}

	function mvm_reset_stats(_)
	{
		Cleanup()
	}
}
