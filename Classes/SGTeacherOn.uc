class SGTeacherOn extends Actor;
public event function PostBeginPlay()
{
    Super.PostBeginPlay();
    class'SGNativeTeacherSession'.static.Start(Self);
    Destroy();
}
defaultproperties
{
    bHidden=true
    bCollideActors=false
    bBlockActors=false
    RemoteRole=ENetRole.ROLE_None
}
