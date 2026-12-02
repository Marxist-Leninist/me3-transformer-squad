class SGNativeTeacherSession extends Object abstract;
static final function SGNativeTeacherObserver Start(Actor Caller)
{
    local SGNativeTeacherObserver Obs;
    local SFXPawn OwnerPawn;
    if (Caller == None || !class'SGIndependentSquadSpawner'.static.LocalPrivateHost(Caller, OwnerPawn)) return None;
    foreach Caller.AllActors(class'SGNativeTeacherObserver', Obs)
    {
        if (!Obs.bDeleteMe && Obs.Host == OwnerPawn) return Obs;
    }
    Obs = Caller.Spawn(class'SGNativeTeacherObserver', OwnerPawn);
    if (Obs != None && !Obs.Open(OwnerPawn)) { Obs.Destroy(); return None; }
    return Obs;
}
