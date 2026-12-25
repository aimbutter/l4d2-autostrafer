#include <sourcemod>
#include <sdktools>
#include <clientprefs>

#pragma newdecls required
#pragma semicolon 1

#define MAX_MOVE 450.0
#define AIR_SPEED_CAP 30.0
#define DEFAULT_MAX_SPEED 220.0
#define DUCK_SCALE 0.34
#define POWER_STEP 0.10

enum AutostrafeType
{
	Autostrafe_1Tick = 1,
	Autostrafe_Autogain,
	Autostrafe_AutogainNSL,
	Autostrafe_Basic
};

enum AutostrafeOverride
{
	Override_Normal = 0,    // Pauses on W/S; autostrafer overrides A/D
	Override_W_Okay,        // Pauses on S only; allows holding W while strafing
	Override_All            // Pauses on any manual WASD key
};

bool g_bEnabled[MAXPLAYERS + 1];
AutostrafeType g_iType[MAXPLAYERS + 1];
AutostrafeOverride g_iOverride[MAXPLAYERS + 1];
bool g_bAutogainBasicStrafer[MAXPLAYERS + 1];
float g_flOldYaw[MAXPLAYERS + 1];
bool g_bResetYaw[MAXPLAYERS + 1] = {true, ...};
float g_flPower[MAXPLAYERS + 1] = {1.0, ...};
int g_iOnGroundCount[MAXPLAYERS + 1] = {1, ...};
bool g_bHasAccess[MAXPLAYERS + 1];

int g_iSurfaceFrictionOffset = -2; // -2 = unchecked, -1 = not found
int g_iAdminFlags = 0;
float g_flTickInterval = 0.033333;

ConVar sv_airaccelerate = null;
ConVar g_cvDefaultEnabled = null;
ConVar g_cvDefaultMode = null;
ConVar g_cvMaxPower = null;
ConVar g_cvSurvivorsOnly = null;
ConVar g_cvAdminFlag = null;
ConVar g_cvGraceTick = null;

Cookie g_hCookieEnabled = null;
Cookie g_hCookieType = null;
Cookie g_hCookieOverride = null;
Cookie g_hCookieAutogainBSS = null;
Cookie g_hCookiePower = null;

public Plugin myinfo =
{
	name = "[L4D2] AutoStrafer",
	author = "xutaxkamay, oblivious, KiD Fearless, rtldg (L4D2 Port)",
	description = "Standalone AutoStrafer with original xutax 1-Tick and oblivious Autogain ported from shavit's TAS",
	version = "1.4",
	url = "https://github.com/shavitush/bhoptimer"
};

public void OnPluginStart()
{
	sv_airaccelerate = FindConVar("sv_airaccelerate");
	RefreshTickInterval();

	g_cvDefaultEnabled = CreateConVar("sm_autostrafer_default_enabled", "0",
		"Default AutoStrafer enabled state for players without saved preferences.", _, true, 0.0, true, 1.0);
	g_cvDefaultMode = CreateConVar("sm_autostrafer_default_mode", "1",
		"Default mode for players without saved preferences (1=1-Tick, 2=Autogain, 3=Autogain NSL, 4=Basic).", _, true, 1.0, true, 4.0);
	g_cvMaxPower = CreateConVar("sm_autostrafer_max_power", "2.0",
		"Maximum allowed 1-Tick power multiplier.", _, true, 0.1, true, 10.0);
	g_cvSurvivorsOnly = CreateConVar("sm_autostrafer_survivors_only", "1",
		"Restrict AutoStrafer to Survivors (Team 2).", _, true, 0.0, true, 1.0);
	g_cvAdminFlag = CreateConVar("sm_autostrafer_admin_flag", "",
		"Admin flag(s) required to use AutoStrafer (e.g. \"b\" or \"z\"). Leave empty for everyone.");
	g_cvGraceTick = CreateConVar("sm_autostrafer_grace_tick", "0",
		"Allow strafing on the first tick touching the ground (for auto-bhop servers).", _, true, 0.0, true, 1.0);

	g_cvAdminFlag.AddChangeHook(OnAdminFlagChanged);
	AutoExecConfig(true, "autostrafer");

	g_hCookieEnabled = RegClientCookie("autostrafer_enabled", "AutoStrafer enabled state (0/1)", CookieAccess_Private);
	g_hCookieType = RegClientCookie("autostrafer_type", "AutoStrafer mode (1-4)", CookieAccess_Private);
	g_hCookieOverride = RegClientCookie("autostrafer_override", "AutoStrafer key override (0-2)", CookieAccess_Private);
	g_hCookieAutogainBSS = RegClientCookie("autostrafer_autogainbss", "Autogain Basic Strafer assist (0/1)", CookieAccess_Private);
	g_hCookiePower = RegClientCookie("autostrafer_power", "AutoStrafer 1-Tick power multiplier", CookieAccess_Private);

	AddCommandListener(CommandListener_HoldStrafe, "+autostrafe");
	AddCommandListener(CommandListener_HoldStrafe, "-autostrafe");
	AddCommandListener(CommandListener_HoldStrafe, "+autostrafer");
	AddCommandListener(CommandListener_HoldStrafe, "-autostrafer");

	RegConsoleCmd("sm_autostrafe", Command_AutoStrafe, "Toggle AutoStrafer: !autostrafe [0|1]");
	RegConsoleCmd("sm_autostrafer", Command_AutoStrafe, "Toggle AutoStrafer: !autostrafer [0|1]");
	RegConsoleCmd("sm_strafetype", Command_StrafeType, "Switch mode: !strafetype [0=Off|1=1-Tick|2=Autogain|3=Autogain NSL|4=Basic]");
	RegConsoleCmd("sm_autogainbss", Command_AutogainBSS, "Toggle Basic Strafer assist in Autogain: !autogainbss [0|1]");
	RegConsoleCmd("sm_strafeoverride", Command_StrafeOverride, "Key override: !strafeoverride [0=Normal|1=W Okay|2=All]");
	RegConsoleCmd("sm_strafepower", Command_StrafePower, "Set 1-Tick power multiplier: !strafepower <value>");
	RegConsoleCmd("sm_strafemenu", Command_StrafeMenu, "Open the AutoStrafer settings menu.");
	RegConsoleCmd("sm_tasm", Command_StrafeMenu, "Open the AutoStrafer settings menu.");

	UpdateAdminFlagCache();

	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientConnected(i))
		{
			OnClientConnected(i);

			if (IsClientInGame(i) && !IsFakeClient(i))
			{
				RefreshClientAccess(i);

				if (AreClientCookiesCached(i))
				{
					OnClientCookiesCached(i);
				}
			}
		}
	}
}

public void OnMapStart()
{
	RefreshTickInterval();
}

public void OnConfigsExecuted()
{
	UpdateAdminFlagCache();

	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i))
		{
			RefreshClientAccess(i);
		}
	}
}

public void OnAdminFlagChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	UpdateAdminFlagCache();

	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i))
		{
			RefreshClientAccess(i);
		}
	}
}

void RefreshTickInterval()
{
	float ti = GetTickInterval();
	g_flTickInterval = (ti > 0.0) ? ti : (1.0 / 30.0);
}

void UpdateAdminFlagCache()
{
	char flags[32];
	g_cvAdminFlag.GetString(flags, sizeof(flags));
	TrimString(flags);
	g_iAdminFlags = (flags[0] != '\0') ? ReadFlagString(flags) : 0;
}

void RefreshClientAccess(int client)
{
	if (g_iAdminFlags == 0)
	{
		g_bHasAccess[client] = true;
	}
	else
	{
		g_bHasAccess[client] = CheckCommandAccess(client, "sm_autostrafer_access", g_iAdminFlags, true);
	}
}

bool HasAccess(int client)
{
	return (g_iAdminFlags == 0 || g_bHasAccess[client]);
}

void ResetClientToDefaults(int client, bool saveCookies)
{
	g_bEnabled[client] = g_cvDefaultEnabled.BoolValue;

	int defMode = g_cvDefaultMode.IntValue;
	if (defMode < view_as<int>(Autostrafe_1Tick) || defMode > view_as<int>(Autostrafe_Basic))
		defMode = view_as<int>(Autostrafe_1Tick);

	g_iType[client] = view_as<AutostrafeType>(defMode);
	g_iOverride[client] = Override_W_Okay;
	g_bAutogainBasicStrafer[client] = true;
	g_flPower[client] = ClampPower(1.0);
	g_bResetYaw[client] = true;

	if (saveCookies)
	{
		SaveCookieInt(client, g_hCookieEnabled, g_bEnabled[client] ? 1 : 0);
		SaveCookieInt(client, g_hCookieType, view_as<int>(g_iType[client]));
		SaveCookieInt(client, g_hCookieOverride, view_as<int>(g_iOverride[client]));
		SaveCookieInt(client, g_hCookieAutogainBSS, g_bAutogainBasicStrafer[client] ? 1 : 0);
		SaveCookieFloat(client, g_hCookiePower, g_flPower[client]);
	}
}

public void OnClientConnected(int client)
{
	ResetClientToDefaults(client, false);
	g_flOldYaw[client] = 0.0;
	g_iOnGroundCount[client] = 1;
	g_bHasAccess[client] = (g_iAdminFlags == 0);
}

public void OnClientPostAdminCheck(int client)
{
	if (!IsFakeClient(client))
	{
		RefreshClientAccess(client);
	}
}

public void OnClientDisconnect(int client)
{
	g_bEnabled[client] = false;
	g_bResetYaw[client] = true;
	g_iOnGroundCount[client] = 1;
	g_bHasAccess[client] = false;
}

public void OnClientCookiesCached(int client)
{
	if (IsFakeClient(client))
		return;

	char buffer[16];

	g_hCookieEnabled.Get(client, buffer, sizeof(buffer));
	if (buffer[0] != '\0')
		g_bEnabled[client] = (StringToInt(buffer) != 0);

	g_hCookieType.Get(client, buffer, sizeof(buffer));
	if (buffer[0] != '\0')
	{
		int val = StringToInt(buffer);
		if (val >= view_as<int>(Autostrafe_1Tick) && val <= view_as<int>(Autostrafe_Basic))
			g_iType[client] = view_as<AutostrafeType>(val);
	}

	g_hCookieOverride.Get(client, buffer, sizeof(buffer));
	if (buffer[0] != '\0')
	{
		int val = StringToInt(buffer);
		if (val >= view_as<int>(Override_Normal) && val <= view_as<int>(Override_All))
			g_iOverride[client] = view_as<AutostrafeOverride>(val);
	}

	g_hCookieAutogainBSS.Get(client, buffer, sizeof(buffer));
	if (buffer[0] != '\0')
		g_bAutogainBasicStrafer[client] = (StringToInt(buffer) != 0);

	g_hCookiePower.Get(client, buffer, sizeof(buffer));
	if (buffer[0] != '\0')
	{
		float val;
		if (StringToFloatEx(buffer, val) > 0 && val == val)
			g_flPower[client] = ClampPower(val);
	}
}

void SaveCookieInt(int client, Cookie cookie, int value)
{
	if (cookie == null || !IsClientInGame(client) || IsFakeClient(client) || !AreClientCookiesCached(client))
		return;

	char buffer[16];
	IntToString(value, buffer, sizeof(buffer));
	cookie.Set(client, buffer);
}

void SaveCookieFloat(int client, Cookie cookie, float value)
{
	if (cookie == null || !IsClientInGame(client) || IsFakeClient(client) || !AreClientCookiesCached(client))
		return;

	char buffer[16];
	FormatEx(buffer, sizeof(buffer), "%.2f", value);
	cookie.Set(client, buffer);
}

float ClampPower(float val)
{
	if (val != val || val < 0.001)
		return 0.0;

	float maxPower = g_cvMaxPower.FloatValue;
	if (val > maxPower)
		return maxPower;

	return RoundToNearest(val * 100.0) / 100.0;
}

bool ValidateCommandClient(int client)
{
	if (!client || !IsClientInGame(client))
		return false;

	if (!HasAccess(client))
	{
		PrintToChat(client, "\x04[AutoStrafer]\x01 You do not have access to this command.");
		return false;
	}

	return true;
}

public Action CommandListener_HoldStrafe(int client, const char[] command, int args)
{
	if (!client || !IsClientInGame(client) || !HasAccess(client))
		return Plugin_Stop;

	g_bEnabled[client] = (command[0] == '+');
	g_bResetYaw[client] = true;
	return Plugin_Stop;
}

public Action Command_AutoStrafe(int client, int args)
{
	if (!ValidateCommandClient(client))
		return Plugin_Handled;

	if (args > 0)
	{
		char arg[8];
		GetCmdArg(1, arg, sizeof(arg));
		int val;
		if (StringToIntEx(arg, val) == 0)
		{
			PrintToChat(client, "\x04[AutoStrafer]\x01 Usage: !autostrafe [0|1]");
			return Plugin_Handled;
		}
		g_bEnabled[client] = (val != 0);
	}
	else
	{
		g_bEnabled[client] = !g_bEnabled[client];
	}

	g_bResetYaw[client] = true;
	SaveCookieInt(client, g_hCookieEnabled, g_bEnabled[client] ? 1 : 0);
	PrintToChat(client, "\x04[AutoStrafer]\x01 %s", g_bEnabled[client] ? "Enabled" : "Disabled");
	return Plugin_Handled;
}

public Action Command_StrafeType(int client, int args)
{
	if (!ValidateCommandClient(client))
		return Plugin_Handled;

	if (args > 0)
	{
		char arg[8];
		GetCmdArg(1, arg, sizeof(arg));
		int val;
		if (StringToIntEx(arg, val) == 0 || val < 0 || val > view_as<int>(Autostrafe_Basic))
		{
			PrintToChat(client, "\x04[AutoStrafer]\x01 Usage: !strafetype [0=Off | 1=1-Tick | 2=Autogain | 3=Autogain NSL | 4=Basic]");
			return Plugin_Handled;
		}

		if (val == 0)
		{
			g_bEnabled[client] = false;
			g_bResetYaw[client] = true;
			SaveCookieInt(client, g_hCookieEnabled, 0);
			PrintToChat(client, "\x04[AutoStrafer]\x01 Disabled");
			return Plugin_Handled;
		}

		g_iType[client] = view_as<AutostrafeType>(val);
		g_bEnabled[client] = true;
		g_bResetYaw[client] = true;
		SaveCookieInt(client, g_hCookieType, val);
		SaveCookieInt(client, g_hCookieEnabled, 1);
	}
	else
	{
		CycleStrafeType(client);
	}

	char modeName[32];
	GetStrafeTypeName(g_iType[client], modeName, sizeof(modeName));
	PrintToChat(client, "\x04[AutoStrafer]\x01 Mode: %s (%s)", modeName, g_bEnabled[client] ? "Enabled" : "Disabled");
	return Plugin_Handled;
}

void CycleStrafeType(int client)
{
	switch (g_iType[client])
	{
		case Autostrafe_1Tick: g_iType[client] = Autostrafe_Autogain;
		case Autostrafe_Autogain: g_iType[client] = Autostrafe_AutogainNSL;
		case Autostrafe_AutogainNSL: g_iType[client] = Autostrafe_Basic;
		default: g_iType[client] = Autostrafe_1Tick;
	}

	SaveCookieInt(client, g_hCookieType, view_as<int>(g_iType[client]));
}

public Action Command_AutogainBSS(int client, int args)
{
	if (!ValidateCommandClient(client))
		return Plugin_Handled;

	if (args > 0)
	{
		char arg[8];
		GetCmdArg(1, arg, sizeof(arg));
		int val;
		if (StringToIntEx(arg, val) == 0)
		{
			PrintToChat(client, "\x04[AutoStrafer]\x01 Usage: !autogainbss [0|1]");
			return Plugin_Handled;
		}
		g_bAutogainBasicStrafer[client] = (val != 0);
	}
	else
	{
		g_bAutogainBasicStrafer[client] = !g_bAutogainBasicStrafer[client];
	}

	SaveCookieInt(client, g_hCookieAutogainBSS, g_bAutogainBasicStrafer[client] ? 1 : 0);
	PrintToChat(client, "\x04[AutoStrafer]\x01 Autogain Basic Strafer: %s", g_bAutogainBasicStrafer[client] ? "Enabled" : "Disabled");
	return Plugin_Handled;
}

public Action Command_StrafeOverride(int client, int args)
{
	if (!ValidateCommandClient(client))
		return Plugin_Handled;

	if (args > 0)
	{
		char arg[8];
		GetCmdArg(1, arg, sizeof(arg));
		int val;
		if (StringToIntEx(arg, val) == 0 || val < view_as<int>(Override_Normal) || val > view_as<int>(Override_All))
		{
			PrintToChat(client, "\x04[AutoStrafer]\x01 Usage: !strafeoverride [0=Normal | 1=W Okay | 2=All]");
			return Plugin_Handled;
		}

		g_iOverride[client] = view_as<AutostrafeOverride>(val);
		SaveCookieInt(client, g_hCookieOverride, val);
	}
	else
	{
		CycleOverride(client);
	}

	char name[16];
	GetOverrideName(g_iOverride[client], name, sizeof(name));
	PrintToChat(client, "\x04[AutoStrafer]\x01 Key Override: %s", name);
	return Plugin_Handled;
}

void CycleOverride(int client)
{
	g_iOverride[client] = (g_iOverride[client] == Override_All)
		? Override_Normal
		: view_as<AutostrafeOverride>(view_as<int>(g_iOverride[client]) + 1);

	SaveCookieInt(client, g_hCookieOverride, view_as<int>(g_iOverride[client]));
}

public Action Command_StrafePower(int client, int args)
{
	if (!ValidateCommandClient(client))
		return Plugin_Handled;

	float maxPower = g_cvMaxPower.FloatValue;
	if (args < 1)
	{
		PrintToChat(client, "\x04[AutoStrafer]\x01 Power: %.2f (Usage: !strafepower <0.0 - %.2f>)", g_flPower[client], maxPower);
		return Plugin_Handled;
	}

	char arg[16];
	GetCmdArg(1, arg, sizeof(arg));
	float raw;
	if (StringToFloatEx(arg, raw) == 0 || raw != raw)
	{
		PrintToChat(client, "\x04[AutoStrafer]\x01 Invalid value. Usage: !strafepower <0.0 - %.2f>", maxPower);
		return Plugin_Handled;
	}

	float clamped = ClampPower(raw);
	g_flPower[client] = clamped;
	SaveCookieFloat(client, g_hCookiePower, clamped);

	if (FloatAbs(raw - clamped) > 0.005)
		PrintToChat(client, "\x04[AutoStrafer]\x01 Power clamped to %.2f (range: 0.00 - %.2f)", clamped, maxPower);
	else
		PrintToChat(client, "\x04[AutoStrafer]\x01 Power set to %.2f", clamped);

	return Plugin_Handled;
}

public Action Command_StrafeMenu(int client, int args)
{
	if (!ValidateCommandClient(client))
		return Plugin_Handled;

	OpenSettingsMenu(client);
	return Plugin_Handled;
}

void OpenSettingsMenu(int client)
{
	char display[64], modeName[32], overrideName[16];
	Menu menu = new Menu(MenuHandler_Settings, MENU_ACTIONS_DEFAULT);
	menu.SetTitle("AutoStrafer Settings\n ");

	FormatEx(display, sizeof(display), "[%s] AutoStrafer", g_bEnabled[client] ? "+" : "-");
	menu.AddItem("toggle", display);

	GetStrafeTypeName(g_iType[client], modeName, sizeof(modeName));
	FormatEx(display, sizeof(display), "Mode: %s", modeName);
	menu.AddItem("mode", display);

	GetOverrideName(g_iOverride[client], overrideName, sizeof(overrideName));
	bool isAutogain = (g_iType[client] == Autostrafe_Autogain || g_iType[client] == Autostrafe_AutogainNSL);
	FormatEx(display, sizeof(display), "Key Override: %s", overrideName);
	menu.AddItem("override", display, isAutogain ? ITEMDRAW_DISABLED : ITEMDRAW_DEFAULT);

	FormatEx(display, sizeof(display), "[%s] Autogain Basic Strafer\n ", g_bAutogainBasicStrafer[client] ? "+" : "-");
	menu.AddItem("autogainbss", display, isAutogain ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);

	bool is1Tick = (g_iType[client] == Autostrafe_1Tick);
	float maxPower = g_cvMaxPower.FloatValue;

	FormatEx(display, sizeof(display), "Power -- (-%.2f) [Current: %.2f]", POWER_STEP, g_flPower[client]);
	menu.AddItem("powerminus", display, (is1Tick && g_flPower[client] > 0.0) ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);

	FormatEx(display, sizeof(display), "Power ++ (+%.2f)\n ", POWER_STEP);
	menu.AddItem("powerplus", display, (is1Tick && g_flPower[client] < maxPower) ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);

	menu.AddItem("reset", "Reset to Defaults");

	menu.ExitButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

public int MenuHandler_Settings(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_Select)
	{
		if (!IsClientInGame(param1) || !HasAccess(param1))
			return 0;

		char info[16];
		menu.GetItem(param2, info, sizeof(info));

		if (StrEqual(info, "toggle"))
		{
			g_bEnabled[param1] = !g_bEnabled[param1];
			g_bResetYaw[param1] = true;
			SaveCookieInt(param1, g_hCookieEnabled, g_bEnabled[param1] ? 1 : 0);
		}
		else if (StrEqual(info, "mode"))
		{
			CycleStrafeType(param1);
		}
		else if (StrEqual(info, "override"))
		{
			CycleOverride(param1);
		}
		else if (StrEqual(info, "autogainbss"))
		{
			g_bAutogainBasicStrafer[param1] = !g_bAutogainBasicStrafer[param1];
			SaveCookieInt(param1, g_hCookieAutogainBSS, g_bAutogainBasicStrafer[param1] ? 1 : 0);
		}
		else if (StrEqual(info, "powerminus"))
		{
			g_flPower[param1] = ClampPower(g_flPower[param1] - POWER_STEP);
			SaveCookieFloat(param1, g_hCookiePower, g_flPower[param1]);
		}
		else if (StrEqual(info, "powerplus"))
		{
			g_flPower[param1] = ClampPower(g_flPower[param1] + POWER_STEP);
			SaveCookieFloat(param1, g_hCookiePower, g_flPower[param1]);
		}
		else if (StrEqual(info, "reset"))
		{
			ResetClientToDefaults(param1, true);
			PrintToChat(param1, "\x04[AutoStrafer]\x01 Settings reset to defaults.");
		}

		OpenSettingsMenu(param1);
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}

	return 0;
}

void GetStrafeTypeName(AutostrafeType type, char[] buffer, int maxlen)
{
	switch (type)
	{
		case Autostrafe_1Tick: strcopy(buffer, maxlen, "1-Tick (Optimal)");
		case Autostrafe_Autogain: strcopy(buffer, maxlen, "Autogain");
		case Autostrafe_AutogainNSL: strcopy(buffer, maxlen, "Autogain (No Speed Loss)");
		case Autostrafe_Basic: strcopy(buffer, maxlen, "Basic");
	}
}

void GetOverrideName(AutostrafeOverride ov, char[] buffer, int maxlen)
{
	switch (ov)
	{
		case Override_Normal: strcopy(buffer, maxlen, "Normal");
		case Override_W_Okay: strcopy(buffer, maxlen, "W Okay");
		case Override_All: strcopy(buffer, maxlen, "All");
	}
}

float GetSurfaceFriction(int client)
{
	if (g_iSurfaceFrictionOffset == -2)
	{
		g_iSurfaceFrictionOffset = FindDataMapInfo(client, "m_surfaceFriction");
		if (g_iSurfaceFrictionOffset < 0)
		{
			LogMessage("[AutoStrafer] m_surfaceFriction not found in server datamap; defaulting to 1.0.");
		}
	}

	if (g_iSurfaceFrictionOffset > 0)
	{
		float friction = GetEntDataFloat(client, g_iSurfaceFrictionOffset);
		if (friction == friction && friction > 0.0)
		{
			return friction;
		}
	}

	return 1.0;
}

float GetEffectiveMaxSpeed(int client, int buttons, bool applyDuckScale)
{
	float flMaxSpeed = GetEntPropFloat(client, Prop_Send, "m_flMaxspeed");
	if (flMaxSpeed != flMaxSpeed || flMaxSpeed <= 0.0)
		flMaxSpeed = DEFAULT_MAX_SPEED;

	if (applyDuckScale && (buttons & IN_DUCK))
	{
		float duckCap = MAX_MOVE * DUCK_SCALE;
		if (flMaxSpeed > duckCap)
			flMaxSpeed = duckCap;
	}

	return flMaxSpeed;
}

bool IsBlockedL4D2State(int client)
{
	int team = GetClientTeam(client);

	if (g_cvSurvivorsOnly.BoolValue && team != 2)
		return true;

	if (team == 2)
	{
		if (GetEntProp(client, Prop_Send, "m_isIncapacitated", 1) ||
			GetEntProp(client, Prop_Send, "m_isHangingFromLedge", 1) ||
			GetEntPropEnt(client, Prop_Send, "m_pummelAttacker") != -1 ||
			GetEntPropEnt(client, Prop_Send, "m_carryAttacker") != -1 ||
			GetEntPropEnt(client, Prop_Send, "m_pounceAttacker") != -1 ||
			GetEntPropEnt(client, Prop_Send, "m_jockeyAttacker") != -1 ||
			GetEntPropEnt(client, Prop_Send, "m_tongueOwner") != -1)
		{
			return true;
		}
	}
	else if (team == 3)
	{
		if (GetEntProp(client, Prop_Send, "m_isGhost", 1) ||
			GetEntPropEnt(client, Prop_Send, "m_pummelVictim") != -1 ||
			GetEntPropEnt(client, Prop_Send, "m_carryVictim") != -1 ||
			GetEntPropEnt(client, Prop_Send, "m_pounceVictim") != -1 ||
			GetEntPropEnt(client, Prop_Send, "m_jockeyVictim") != -1 ||
			GetEntPropEnt(client, Prop_Send, "m_tongueVictim") != -1)
		{
			return true;
		}

		int ability = GetEntPropEnt(client, Prop_Send, "m_customAbility");
		if (ability != -1 && IsValidEntity(ability))
		{
			char cls[32];
			GetEntityClassname(ability, cls, sizeof(cls));
			if (StrEqual(cls, "ability_charge") &&
				HasEntProp(ability, Prop_Send, "m_isCharging") &&
				GetEntProp(ability, Prop_Send, "m_isCharging", 1))
			{
				return true;
			}
		}
	}
	else
	{
		return true;
	}

	return false;
}

public Action OnPlayerRunCmd(int client, int &buttons, int &impulse, float vel[3], float angles[3], int &weapon, int &subtype, int &cmdnum, int &tickcount, int &seed, int mouse[2])
{
	if (!g_bEnabled[client] || !HasAccess(client) || IsFakeClient(client) || !IsPlayerAlive(client))
	{
		g_flOldYaw[client] = angles[1];
		g_bResetYaw[client] = true;
		return Plugin_Continue;
	}

	if (GetEntityMoveType(client) != MOVETYPE_WALK || GetEntProp(client, Prop_Data, "m_nWaterLevel") > 1 || IsBlockedL4D2State(client))
	{
		g_flOldYaw[client] = angles[1];
		g_bResetYaw[client] = true;
		return Plugin_Continue;
	}

	if (GetEntPropEnt(client, Prop_Send, "m_hGroundEntity") != -1)
		g_iOnGroundCount[client]++;
	else
		g_iOnGroundCount[client] = 0;

	if (g_bResetYaw[client])
	{
		g_flOldYaw[client] = angles[1];
		g_bResetYaw[client] = false;
		return Plugin_Continue;
	}

	float oldyaw = g_flOldYaw[client];
	g_flOldYaw[client] = angles[1];

	int maxGroundCount = g_cvGraceTick.BoolValue ? 1 : 0;
	bool changed = false;

	if (g_iOnGroundCount[client] <= maxGroundCount)
	{
		AutostrafeType type = g_iType[client];

		// Key overrides match shavit-tas.sp (non-Autogain modes only)
		if (type != Autostrafe_Autogain && type != Autostrafe_AutogainNSL)
		{
			if (buttons & IN_BACK)
				return Plugin_Continue;

			if ((buttons & IN_FORWARD) && g_iOverride[client] != Override_W_Okay)
				return Plugin_Continue;

			if ((buttons & (IN_MOVERIGHT | IN_MOVELEFT)) && g_iOverride[client] == Override_All)
				return Plugin_Continue;
		}

		float flAirAccelerate = (sv_airaccelerate != null) ? sv_airaccelerate.FloatValue : 10.0;

		if (type == Autostrafe_1Tick)
		{
			float flSurfaceFriction = GetSurfaceFriction(client);
			DoXutax1Tick(client, buttons, vel, angles,
				flAirAccelerate, flSurfaceFriction, AIR_SPEED_CAP, MAX_MOVE,
				oldyaw, g_flPower[client]);
			changed = true;
		}
		else if (type == Autostrafe_Autogain || type == Autostrafe_AutogainNSL)
		{
			if (g_bAutogainBasicStrafer[client])
			{
				changed = ApplyBasicStrafe(vel, angles[1], oldyaw);
			}

			float flSurfaceFriction = GetSurfaceFriction(client);
			DoAutogain(client, buttons, vel, angles, oldyaw,
				flAirAccelerate, flSurfaceFriction, AIR_SPEED_CAP, MAX_MOVE,
				(type == Autostrafe_AutogainNSL));
		}
		else if (type == Autostrafe_Basic)
		{
			changed = ApplyBasicStrafe(vel, angles[1], oldyaw);
		}
	}

	return changed ? Plugin_Changed : Plugin_Continue;
}

bool ApplyBasicStrafe(float vel[3], float yaw, float oldyaw)
{
	float delta = AngleNormalize(yaw - oldyaw);
	if (delta < 0.0)
	{
		vel[1] = MAX_MOVE;
		return true;
	}
	else if (delta > 0.0)
	{
		vel[1] = -MAX_MOVE;
		return true;
	}

	return false;
}

// Ported from xutaxkamay & KiD Fearless's tas-xutax.inc
float Vec2DToYaw(const float vec[2])
{
	float flYaw = 0.0;

	if (vec[0] != 0.0 || vec[1] != 0.0)
	{
		float vecNormalized[2];
		float flLength = SquareRoot(vec[0] * vec[0] + vec[1] * vec[1]);

		vecNormalized[0] = vec[0] / flLength;
		vecNormalized[1] = vec[1] / flLength;

		flYaw = ArcTangent2(vecNormalized[1], vecNormalized[0]) * (180.0 / FLOAT_PI);
		flYaw = AngleNormalize(flYaw);
	}

	return flYaw;
}

void Solve2DMovementsVars(const float vecWishDir[2], const float vecForward[2], const float vecRight[2], float &flForwardMove, float &flSideMove, float flMaxMove)
{
	float v = vecWishDir[0];
	float w = vecWishDir[1];
	float a = vecForward[0];
	float c = vecRight[0];
	float e = vecForward[1];
	float f = vecRight[1];

	float flDivide = (c * e - a * f);
	if (flDivide == 0.0)
	{
		flForwardMove = flMaxMove;
		flSideMove = 0.0;
	}
	else
	{
		flForwardMove = (c * w - f * v) / flDivide;
		flSideMove = (e * v - a * w) / flDivide;
	}
}

float GetThetaAngleInAir(const float flVelocity[2], float flAirAccelerate, float flMaxSpeed, float flSurfaceFriction, float flFrametime, float flAirSpeedCap)
{
	float flAccelSpeed = flAirAccelerate * flMaxSpeed * flSurfaceFriction * flFrametime;
	float flWantedDotProduct = flAirSpeedCap - flAccelSpeed;

	if (flWantedDotProduct > 0.0)
	{
		float flVelLength2D = SquareRoot(flVelocity[0] * flVelocity[0] + flVelocity[1] * flVelocity[1]);
		if (flVelLength2D == 0.0)
		{
			return 90.0;
		}

		float flCosTheta = flWantedDotProduct / flVelLength2D;
		if (flCosTheta > 1.0)
			flCosTheta = 1.0;
		else if (flCosTheta < -1.0)
			flCosTheta = -1.0;

		return ArcCosine(flCosTheta) * (180.0 / FLOAT_PI);
	}

	return 90.0;
}

void SimulateAirAccelerate(const float flVelocity[2], const float flWishDir[2], float flAirAccelerate, float flMaxSpeed, float flSurfaceFriction, float flFrametime, float flVelocityOutput[2], float flAirSpeedCap)
{
	flVelocityOutput[0] = flVelocity[0];
	flVelocityOutput[1] = flVelocity[1];

	float flWishSpeedCapped = flMaxSpeed;
	if (flWishSpeedCapped > flAirSpeedCap)
		flWishSpeedCapped = flAirSpeedCap;

	float flCurrentSpeed = flVelocity[0] * flWishDir[0] + flVelocity[1] * flWishDir[1];
	float flAddSpeed = flWishSpeedCapped - flCurrentSpeed;
	if (flAddSpeed <= 0.0)
		return;

	float flAccelSpeed = flAirAccelerate * flMaxSpeed * flFrametime * flSurfaceFriction;
	if (flAccelSpeed > flAddSpeed)
		flAccelSpeed = flAddSpeed;

	flVelocityOutput[0] = flVelocity[0] + flAccelSpeed * flWishDir[0];
	flVelocityOutput[1] = flVelocity[1] + flAccelSpeed * flWishDir[1];
}

float GetMaxDeltaInAir(const float flVelocity[2], float flMaxSpeed, float flSurfaceFriction, bool bLeft, float flAirAccelerate, float flAirSpeedCap)
{
	float flTheta = GetThetaAngleInAir(flVelocity, flAirAccelerate, flMaxSpeed, flSurfaceFriction, g_flTickInterval, flAirSpeedCap);
	float flYawVelocity = Vec2DToYaw(flVelocity);

	float flBestYawRight = AngleNormalize(flYawVelocity + flTheta);
	float flBestYawLeft = AngleNormalize(flYawVelocity - flTheta);

	float flTemp[3], vecBestLeft3D[3], vecBestRight3D[3];
	flTemp[0] = 0.0;
	flTemp[1] = flBestYawLeft;
	flTemp[2] = 0.0;
	GetAngleVectors(flTemp, vecBestLeft3D, NULL_VECTOR, NULL_VECTOR);

	flTemp[1] = flBestYawRight;
	GetAngleVectors(flTemp, vecBestRight3D, NULL_VECTOR, NULL_VECTOR);

	float vecBestRight[2], vecBestLeft[2];
	vecBestRight[0] = vecBestRight3D[0];
	vecBestRight[1] = vecBestRight3D[1];
	vecBestLeft[0] = vecBestLeft3D[0];
	vecBestLeft[1] = vecBestLeft3D[1];

	float flCalcVelocityLeft[2], flCalcVelocityRight[2];
	SimulateAirAccelerate(flVelocity, vecBestLeft, flAirAccelerate, flMaxSpeed, flSurfaceFriction, g_flTickInterval, flCalcVelocityLeft, flAirSpeedCap);
	SimulateAirAccelerate(flVelocity, vecBestRight, flAirAccelerate, flMaxSpeed, flSurfaceFriction, g_flTickInterval, flCalcVelocityRight, flAirSpeedCap);

	float flNewBestYawLeft = Vec2DToYaw(flCalcVelocityLeft);
	float flNewBestYawRight = Vec2DToYaw(flCalcVelocityRight);

	if (bLeft)
		return FloatAbs(AngleNormalize(flYawVelocity - flNewBestYawLeft));
	else
		return FloatAbs(AngleNormalize(flYawVelocity - flNewBestYawRight));
}

void GetIdealMovementsInAir(float flYawWantedDir, const float flVelocity[2], float flMaxSpeed, float flSurfaceFriction, float &flForwardMove, float &flSideMove, bool bPreferRight, float flAirAccelerate, float flMaxMove, float flAirSpeedCap)
{
	float flYawVelocity = Vec2DToYaw(flVelocity);
	float flTheta = GetThetaAngleInAir(flVelocity, flAirAccelerate, flMaxSpeed, flSurfaceFriction, g_flTickInterval, flAirSpeedCap);

	float flBestYawRight = AngleNormalize(flYawVelocity + flTheta);
	float flBestYawLeft = AngleNormalize(flYawVelocity - flTheta);

	float vecBestDirLeft[3], vecBestDirRight[3];
	float tempAngle[3];
	tempAngle[0] = 0.0;
	tempAngle[1] = flBestYawRight;
	tempAngle[2] = 0.0;
	GetAngleVectors(tempAngle, vecBestDirRight, NULL_VECTOR, NULL_VECTOR);

	tempAngle[1] = flBestYawLeft;
	GetAngleVectors(tempAngle, vecBestDirLeft, NULL_VECTOR, NULL_VECTOR);

	float vecBestDir[2];
	float flDiffYaw = AngleNormalize(flYawWantedDir - flYawVelocity);

	if (flDiffYaw > 0.0)
	{
		vecBestDir[0] = vecBestDirRight[0];
		vecBestDir[1] = vecBestDirRight[1];
	}
	else if (flDiffYaw < 0.0)
	{
		vecBestDir[0] = vecBestDirLeft[0];
		vecBestDir[1] = vecBestDirLeft[1];
	}
	else if (bPreferRight)
	{
		vecBestDir[0] = vecBestDirRight[0];
		vecBestDir[1] = vecBestDirRight[1];
	}
	else
	{
		vecBestDir[0] = vecBestDirLeft[0];
		vecBestDir[1] = vecBestDirLeft[1];
	}

	float vecForwardWantedDir3D[3], vecRightWantedDir3D[3];
	float vecForwardWantedDir[2], vecRightWantedDir[2];

	tempAngle[1] = flYawWantedDir;
	GetAngleVectors(tempAngle, vecForwardWantedDir3D, vecRightWantedDir3D, NULL_VECTOR);

	vecForwardWantedDir[0] = vecForwardWantedDir3D[0];
	vecForwardWantedDir[1] = vecForwardWantedDir3D[1];
	vecRightWantedDir[0] = vecRightWantedDir3D[0];
	vecRightWantedDir[1] = vecRightWantedDir3D[1];

	Solve2DMovementsVars(vecBestDir, vecForwardWantedDir, vecRightWantedDir, flForwardMove, flSideMove, flMaxMove);

	float flLengthMovements = SquareRoot(flForwardMove * flForwardMove + flSideMove * flSideMove);
	if (flLengthMovements != 0.0)
	{
		flForwardMove /= flLengthMovements;
		flSideMove /= flLengthMovements;
	}
}

void DoXutax1Tick(int client, int buttons, float vel[3], const float angles[3], float flAirAccelerate, float flSurfaceFriction, float flAirSpeedCap, float flMaxMove, float flOldYawAngle, float fPower)
{
	// Clear out forward so Override_W_Okay behaves cleanly
	vel[0] = 0.0;

	float flForwardMove, flSideMove;
	float flMaxSpeed = GetEffectiveMaxSpeed(client, buttons, true);
	float flVelocity[3], flVelocity2D[2];

	GetEntPropVector(client, Prop_Data, "m_vecVelocity", flVelocity);
	flVelocity2D[0] = flVelocity[0];
	flVelocity2D[1] = flVelocity[1];

	GetIdealMovementsInAir(angles[1], flVelocity2D, flMaxSpeed, flSurfaceFriction, flForwardMove, flSideMove, true, flAirAccelerate, flMaxMove, flAirSpeedCap);

	float flAngleDifference = AngleNormalize(angles[1] - flOldYawAngle);
	float flCurrentAngles = FloatAbs(flAngleDifference);

	// Right
	if (flAngleDifference < 0.0)
	{
		float flMaxDelta = GetMaxDeltaInAir(flVelocity2D, flMaxSpeed, flSurfaceFriction, true, flAirAccelerate, flAirSpeedCap);

		if (flCurrentAngles <= flMaxDelta * fPower)
		{
			vel[0] = flForwardMove * flMaxMove;
			vel[1] = flSideMove * flMaxMove;
		}
		else
		{
			vel[1] = flMaxMove;
		}
	}
	else if (flAngleDifference > 0.0)
	{
		float flMaxDelta = GetMaxDeltaInAir(flVelocity2D, flMaxSpeed, flSurfaceFriction, false, flAirAccelerate, flAirSpeedCap);

		if (flCurrentAngles <= flMaxDelta * fPower)
		{
			vel[0] = flForwardMove * flMaxMove;
			vel[1] = flSideMove * flMaxMove;
		}
		else
		{
			vel[1] = -flMaxMove;
		}
	}
	else
	{
		vel[0] = flForwardMove * flMaxMove;
		vel[1] = flSideMove * flMaxMove;
	}
}

// Ported from oblivious's tas-oblivious.inc (ObliviousOnPlayerRunCmd)
void DoAutogain(int client, int buttons, float vel[3], const float angles[3], float oldyaw,
	float air_accelerate, float surface_friction, float flAirSpeedCap, float flMaxMove, bool no_speed_loss)
{
	float flMaxSpeed = GetEffectiveMaxSpeed(client, buttons, false);

	bool set_back = (vel[0] == 0.0 && vel[1] == 0.0);
	if (set_back)
		vel[1] = flMaxMove;

	float velocity[3], velocity_opt[3];
	GetEntPropVector(client, Prop_Data, "m_vecVelocity", velocity);
	velocity_opt[0] = velocity[0];
	velocity_opt[1] = velocity[1];
	velocity_opt[2] = velocity[2];

	float vel_yaw = RadToDeg(ArcTangent2(velocity[1], velocity[0]));
	float delta_opt = -AngleNormalize(angles[1] - vel_yaw);

	if (GetLength2D(velocity) == 0.0)
		delta_opt = 90.0;

	float yawDelta = AngleNormalize(angles[1] - oldyaw);
	if (vel[0] != 0.0 && vel[1] == 0.0)
	{
		float sign = (vel[0] > 0.0) ? -1.0 : 1.0;
		if (yawDelta > 0.0)
			sign = -sign;
		delta_opt = -AngleNormalize(angles[1] - (vel_yaw + (90.0 * sign)));
	}
	if (vel[0] != 0.0 && vel[1] != 0.0)
	{
		float sign = (vel[1] > 0.0) ? -1.0 : 1.0;
		if (vel[0] < 0.0)
			sign = -sign;
		delta_opt = -AngleNormalize(angles[1] - (vel_yaw + (45.0 * sign)));
	}

	float frac = 1.0;
	if ((buttons & IN_DUCK) && no_speed_loss)
		frac = DUCK_SCALE;

	float _addspeed = 0.0;
	if (!set_back)
	{
		float _fore[3], _side[3], _wishvel[3], _wishdir[3];
		GetAngleVectors(angles, _fore, _side, NULL_VECTOR);

		_fore[2] = 0.0;
		_side[2] = 0.0;
		NormalizeVector(_fore, _fore);
		NormalizeVector(_side, _side);

		for (int i = 0; i < 2; i++)
			_wishvel[i] = _fore[i] * vel[0] * frac + _side[i] * vel[1] * frac;

		float _wishspeed = NormalizeVector(_wishvel, _wishdir);
		if (_wishspeed > flMaxSpeed)
			_wishspeed = flMaxSpeed;

		float _wishspd = _wishspeed;
		if (_wishspd > flAirSpeedCap)
			_wishspd = flAirSpeedCap;

		float _currentspeed = GetVectorDotProduct(velocity, _wishdir);
		_addspeed = _wishspd - _currentspeed;
		if (_addspeed < 0.0)
			_addspeed = 0.0;
	}

	float fore[3], side[3], wishvel[3], wishdir[3];
	float tmp[3];
	tmp[0] = 0.0;
	tmp[1] = AngleNormalize(angles[1] + delta_opt);
	tmp[2] = 0.0;
	GetAngleVectors(tmp, fore, side, NULL_VECTOR);

	fore[2] = 0.0;
	side[2] = 0.0;
	NormalizeVector(fore, fore);
	NormalizeVector(side, side);

	for (int i = 0; i < 2; i++)
		wishvel[i] = fore[i] * vel[0] * frac + side[i] * vel[1] * frac;

	float wishspeed = NormalizeVector(wishvel, wishdir);
	if (wishspeed > flMaxSpeed)
		wishspeed = flMaxSpeed;

	float wishspd = wishspeed;
	if (wishspd > flAirSpeedCap)
		wishspd = flAirSpeedCap;

	float currentspeed = GetVectorDotProduct(velocity, wishdir);
	float addspeed = wishspd - currentspeed;

	if (no_speed_loss)
	{
		addspeed = FloatAbs(addspeed - _addspeed);
	}
	else
	{
		addspeed -= _addspeed;
		if (addspeed > flAirSpeedCap)
			addspeed = flAirSpeedCap;
	}

	if (addspeed < 0.0)
		addspeed = 0.0;

	float accelspeed = wishspeed * air_accelerate * g_flTickInterval * surface_friction;
	if (accelspeed > addspeed)
		accelspeed = addspeed;

	for (int i = 0; i < 3; i++)
		velocity_opt[i] += accelspeed * wishdir[i];

	float new_vel[3];
	float numer = velocity_opt[0] * velocity[0] + velocity_opt[1] * velocity[1];
	float denom = GetLength2D(velocity_opt) * GetLength2D(velocity);
	float ang = 0.0;

	if (denom > 0.0 && denom > numer)
	{
		float ratio = numer / denom;
		if (ratio < -1.0)
			ratio = -1.0;
		ang = RadToDeg(ArcCosine(ratio));
	}

	// Rotate velocity_opt back onto the original velocity direction without bias on W/S-only input
	float cross = (velocity_opt[0] * velocity[1]) - (velocity_opt[1] * velocity[0]);
	if (cross < 0.0)
		ang = -ang;

	float st = Sine(DegToRad(ang));
	float ct = Cosine(DegToRad(ang));

	new_vel[0] = (velocity_opt[0] * ct) - (velocity_opt[1] * st);
	new_vel[1] = (velocity_opt[0] * st) + (velocity_opt[1] * ct);
	new_vel[2] = velocity_opt[2];

	float newSpeed = GetVectorLength(new_vel);
	if (newSpeed == newSpeed && newSpeed < 99999.0 && newSpeed > 0.0)
	{
		SetEntPropVector(client, Prop_Data, "m_vecVelocity", new_vel);
		SetEntPropVector(client, Prop_Data, "m_vecAbsVelocity", new_vel);
	}

	if (set_back)
		vel[1] = 0.0;
}

float GetLength2D(const float vec[3])
{
	return SquareRoot(vec[0] * vec[0] + vec[1] * vec[1]);
}

float AngleNormalize(float angle)
{
	if (angle != angle)
		return 0.0;

	angle = (angle + 180.0) % 360.0;
	if (angle < 0.0)
		angle += 360.0;
	return angle - 180.0;
}
