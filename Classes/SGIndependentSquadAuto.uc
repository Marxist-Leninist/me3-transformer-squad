class SGIndependentSquadAuto extends Actor config(Game);

var config bool bStartEnabled;
var config bool bStartEnemyEnabled;
var int ProbeCount;
var bool bFinished;

public static function string GetLocalString(optional int @Switch, optional PlayerReplicationInfo RelatedPRI_1,
                                             optional PlayerReplicationInfo RelatedPRI_2)
{
    if (default.bStartEnabled) { return "3 AI teammates queued"; }
    return "3 native AI teammates queued";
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
    class'SGNativeTeacherSession'.static.Start(Self);
    foreach AllActors(class'SGIndependentSquadModeState', Manual)
    {
        if (!Manual.bDeleteMe)
        {
            ManualAllies = ManualAllies || Manual.bManualAllies;
            ManualEnemy = ManualEnemy || Manual.bManualEnemy;
        }
    }
    if (!ManualAllies)
    {
        foreach AllActors(class'SGIndependentSquadSpawner', Spawner)
        {
            if (!Spawner.bDeleteMe && Spawner.HostPawn == Host) { break; }
        }
        if (Spawner == None || Spawner.bDeleteMe || Spawner.HostPawn != Host)
        {
            Spawner = Spawn(class'SGIndependentSquadSpawner', Host.Controller);
            if (Spawner != None)
            {
                Spawner.HostPawn = Host;
                Spawner.BeginSquad(bStartEnabled);
            }
        }
    }
    if (!ManualEnemy && bStartEnemyEnabled)
    {
        foreach AllActors(class'SGEnemyDirector', Enemy)
        {
            if (!Enemy.bDeleteMe && Enemy.Host == Host) { return; }
        }
        Enemy = Spawn(class'SGEnemyDirector', Host);
        if (Enemy != None) { Enemy.Begin(Host); }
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
