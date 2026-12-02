class SGIndependentSquadCommand extends Actor abstract;
var bool bRequestOrders;

public event function PostBeginPlay()
{
    Super.PostBeginPlay();
    Activate(bRequestOrders);
    Destroy();
}

public final function Activate(bool bEnabled)
{
    local SFXPawn Host;
    local SGIndependentSquadModeState Manual;
    local SGIndependentSquadSpawner Spawner;
    if (!class'SGIndependentSquadSpawner'.static.LocalPrivateHost(Self, Host))
    {
        return;
    }
    foreach AllActors(class'SGIndependentSquadModeState', Manual)
    {
        if (!Manual.bDeleteMe) { break; }
    }
    if (Manual == None || Manual.bDeleteMe) { Manual = Spawn(class'SGIndependentSquadModeState'); }
    if (Manual != None) { Manual.bManualAllies = true; }
    foreach AllActors(class'SGIndependentSquadSpawner', Spawner)
    {
        if (!Spawner.bDeleteMe && (Spawner.HostPawn == Host || Spawner.OriginalHostPC == Host.Controller))
        {
            Spawner.HostPawn = Host;
            Spawner.BeginSquad(bEnabled);
            return;
        }
    }
    // Off is also a valid initial launch mode: enroll the same three stock
    // allies, leaving the Transformer disabled from the first decision.
    Spawner = Spawn(class'SGIndependentSquadSpawner', Host.Controller);
    if (Spawner != None)
    {
        Spawner.HostPawn = Host;
        Spawner.BeginSquad(bEnabled);
    }
}

defaultproperties
{
    RemoteRole=ENetRole.ROLE_None
    bHidden=true
    bCollideActors=false
    bBlockActors=false
}
