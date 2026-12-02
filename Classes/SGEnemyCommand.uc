class SGEnemyCommand extends Actor abstract;

var bool bEnable;

public event function PostBeginPlay()
{
    local SGEnemyDirector Director;
    local SFXPawn Host;
    local SGIndependentSquadModeState Manual;
    local PlayerController PC;
    Super.PostBeginPlay();
    if (class'SGIndependentSquadSpawner'.static.LocalPrivateHost(Self, Host))
    {
        foreach AllActors(class'SGIndependentSquadModeState', Manual)
        {
            if (!Manual.bDeleteMe) { break; }
        }
        if (Manual == None || Manual.bDeleteMe) { Manual = Spawn(class'SGIndependentSquadModeState'); }
        if (Manual != None) { Manual.bManualEnemy = true; }
        PC = PlayerController(Host.Controller);
        foreach AllActors(class'SGEnemyDirector', Director)
        {
            if (!Director.bDeleteMe && Director.Host == Host)
            {
                if (bEnable) { Director.Report(); }
                else { Director.Destroy(); PC.ClientMessage("SG enemy model OFF"); }
                Destroy();
                return;
            }
        }
        if (bEnable)
        {
            Director = Spawn(class'SGEnemyDirector', Host);
            if (Director != None) Director.Begin(Host);
        }
        else { PC.ClientMessage("SG enemy model OFF"); }
    }
    Destroy();
}

defaultproperties
{
    bHidden=true
    bCollideActors=false
    bBlockActors=false
    RemoteRole=ENetRole.ROLE_None
}
