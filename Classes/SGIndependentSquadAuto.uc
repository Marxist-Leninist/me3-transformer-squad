class SGIndependentSquadAuto extends Actor config(Game);

var config bool bStartEnabled;
var config bool bStartEnemyEnabled;
var int ProbeCount;
var bool bFinished;
var PlayerController HostPC;
var bool bDefaultAllies;
var bool bDefaultEnemy;
var int ModeWaitCount;

public static function string GetLocalString(optional int @Switch, optional PlayerReplicationInfo RelatedPRI_1,
                                             optional PlayerReplicationInfo RelatedPRI_2)
{
    return "3 AI teammates queued";
}

public event function PostBeginPlay()
{
    local Actor Existing;
    Super.PostBeginPlay();
    if (int(Role) != 3 || WorldInfo == None || WorldInfo.Game == None ||
        WorldInfo.Game.IsA('SFXGameInfoMP_Lobby') || !WorldInfo.Game.IsA('SFXGameInfoMP'))
    {
        Destroy();
        return;
    }
    // StartMatch may be called twice. The completed marker stays in this world
    // without ticking, so manual Off remains in effect until map travel.
    foreach AllActors(class'Actor', Existing)
    {
        if (Existing != Self && !Existing.bDeleteMe && Existing.Class == Class)
        {
            Destroy();
            return;
        }
    }
    SetTimer(0.5, true, 'WaitForPrivateHost');
}

public final function WaitForPrivateHost()
{
    local SFXPawn Host;
    local SFXGRI GRI;
    local SGIndependentSquadSpawner Spawner;
    local SGEnemyDirector Enemy;
    local SGHotPolicyControl Control;
    local SGIndependentSquadModeState Manual;
    local bool ManualAllies;
    local bool ManualEnemy;
    if (bFinished) { ClearTimer('WaitForPrivateHost'); return; }
    ProbeCount++;
    if (ProbeCount > 180) { bFinished = true; ClearTimer('WaitForPrivateHost'); return; }
    if (!class'SGIndependentSquadSpawner'.static.LocalPrivateHost(Self, Host)) { return; }
    GRI = SFXGRI(WorldInfo.GRI);
    if (Host.PlayerReplicationInfo == None || Host.Health <= 0 || Host.bIsDowned ||
        Host.bHidden || GRI == None || GRI.WaveCoordinator == None || GRI.DifficultyHandler == None)
    {
        return;
    }
    bFinished = true;
    ClearTimer('WaitForPrivateHost');
    HostPC = PlayerController(Host.Controller);
    bDefaultAllies = bStartEnabled;
    bDefaultEnemy = bStartEnemyEnabled;
    foreach AllActors(class'SGIndependentSquadModeState', Manual)
    {
        if (!Manual.bDeleteMe)
        {
            ManualAllies = ManualAllies || Manual.bManualAllies;
            ManualEnemy = ManualEnemy || Manual.bManualEnemy;
        }
    }
    foreach AllActors(class'SGIndependentSquadSpawner', Spawner)
    {
        if (!Spawner.bDeleteMe && Spawner.OriginalHostPC == HostPC) break;
    }
    if (Spawner == None || Spawner.bDeleteMe || Spawner.OriginalHostPC != HostPC)
    {
        Spawner = Spawn(class'SGIndependentSquadSpawner', HostPC);
        if (Spawner != None)
        {
            Spawner.HostPawn = Host;
            // Enroll immediately with stock behavior. An initial native-only
            // request must reach the guard before any Transformer marks a pawn.
            Spawner.BeginSquad(false);
        }
    }
    else if (ManualAllies) bDefaultAllies = Spawner.bRequestedEnabled;
    if (ManualEnemy)
    {
        bDefaultEnemy = false;
        foreach AllActors(class'SGEnemyDirector', Enemy)
        {
            if (!Enemy.bDeleteMe && Enemy.Host == Host) { bDefaultEnemy = true; break; }
        }
    }
    Control = Spawn(class'SGHotPolicyControl', HostPC);
    if (Control != None && !Control.Begin(HostPC)) Control.Destroy();
    SetTimer(0.5, true, 'ApplyStartupDefaults');
}

public final function ApplyStartupDefaults()
{
    local SGHotModeState S;
    if (!class'SGHotSquadMode'.static.PrivateLocal(HostPC))
    {
        ClearTimer('ApplyStartupDefaults');
        return;
    }
    S = class'SGHotSquadMode'.static.GetModeState(HostPC, false);
    if (S != None && S.bHaveOffer && S.Revision > 0)
    {
        ClearTimer('ApplyStartupDefaults');
        return;
    }
    ModeWaitCount++;
    if (ModeWaitCount >= 8)
    {
        if (class'SGHotSquadMode'.static.Apply(HostPC, 0, bDefaultAllies, bDefaultEnemy, true) ||
            ModeWaitCount >= 120) ClearTimer('ApplyStartupDefaults');
    }
}

defaultproperties
{
    bStartEnabled=true
    bStartEnemyEnabled=true
    RemoteRole=ENetRole.ROLE_None
    bHidden=true
    bCollideActors=false
    bBlockActors=false
}
