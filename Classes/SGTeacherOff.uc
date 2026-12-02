class SGTeacherOff extends Actor;
public event function PostBeginPlay()
{
    local SGNativeTeacherObserver Obs;
    local SFXPawn H;
    Super.PostBeginPlay();
    if (class'SGIndependentSquadSpawner'.static.LocalPrivateHost(Self,H))
    {
        foreach AllActors(class'SGNativeTeacherObserver', Obs) {if (Obs.Host==H && !Obs.bDeleteMe) Obs.Destroy();}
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
