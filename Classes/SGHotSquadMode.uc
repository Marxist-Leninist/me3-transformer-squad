class SGHotSquadMode extends Object abstract;

static final function bool PrivateLocal(PlayerController PC)
{
    local SFXGRI GRI;
    local SFXTelemetryGameSession Session;
    if (PC == None || PC.bDeleteMe || int(PC.Role) != 3 || PC.WorldInfo == None ||
        PC.WorldInfo.bIsLobbyLevel || !PC.IsLocalPlayerController() ||
        PC.WorldInfo.GetALocalPlayerController() != PC || PC.WorldInfo.Game == None ||
        !PC.WorldInfo.Game.IsA('SFXGameInfoMP') || PC.WorldInfo.Game.IsA('SFXGameInfoMP_Lobby')) return false;
    GRI = SFXGRI(PC.WorldInfo.GRI);
    Session = class'SFXTelemetry'.static.GetInstanceGameSession();
    return GRI != None && GRI.bMultiplayer && !GRI.IsGameOver() &&
           Session != None && Session.bPrivateGame;
}

static final function SGHotModeState GetModeState(PlayerController PC, optional bool bCreate)
{
    local SGHotModeState S;
    if (!PrivateLocal(PC)) return None;
    foreach PC.ChildActors(class'SGHotModeState', S)
    {
        if (S.Owner == PC && !S.bDeleteMe) return S;
    }
    if (bCreate) return PC.Spawn(class'SGHotModeState', PC);
    return None;
}

static final function SGIndependentSquadSpawner OwnedSpawner(PlayerController PC)
{
    local SGIndependentSquadSpawner Spawner;
    foreach PC.ChildActors(class'SGIndependentSquadSpawner', Spawner)
    {
        if (Spawner.Owner == PC && !Spawner.bDeleteMe && Spawner.OriginalHostPC == PC) return Spawner;
    }
    return None;
}

static final function bool Belongs(PlayerController PC, Actor Owner, SFXPawn RecordedHost,
                                   SFXPawn LivePawn, SGIndependentSquadSpawner Spawner)
{
    return Owner == PC || (LivePawn != None && RecordedHost == LivePawn) ||
           (Spawner != None && Spawner.HostPawn != None && RecordedHost == Spawner.HostPawn);
}

public static final function int ReadModeBits(PlayerController PC)
{
    local SGIndependentSquadSpawner Spawner;
    local SGEnemyDirector Director;
    local SGNativeTeacherObserver Obs;
    local SFXPawn LivePawn;
    local int Bits;
    if (!PrivateLocal(PC)) return -1;
    Spawner = OwnedSpawner(PC);
    if (Spawner == None || Spawner.Driver == None || Spawner.Driver.bDeleteMe ||
        Spawner.Driver.HostController != PC) return -1;
    LivePawn = SFXPawn(PC.Pawn);
    if (Spawner.Driver.bOrdersEnabled) Bits += 1;
    foreach PC.AllActors(class'SGEnemyDirector', Director)
    {
        if (!Director.bDeleteMe && Belongs(PC, Director.Owner, Director.Host, LivePawn, Spawner) &&
            Director.IsTimerActive('Step')) { Bits += 2; break; }
    }
    foreach PC.AllActors(class'SGNativeTeacherObserver', Obs)
    {
        if (!Obs.bDeleteMe && Belongs(PC, Obs.Owner, Obs.Host, LivePawn, Spawner) &&
            Obs.bOpened && Obs.IsTimerActive('Sample')) { Bits += 4; break; }
    }
    return Bits;
}

static final function bool ApplyAllies(SGIndependentSquadSpawner Spawner, bool Enabled)
{
    if (Spawner == None || Spawner.bDeleteMe) return false;
    Spawner.bRequestedEnabled = Enabled;
    if (Spawner.Driver == None || Spawner.Driver.bDeleteMe) return false;
    if (!Spawner.Driver.SetOrdersEnabled(Enabled) || Spawner.Driver.bOrdersEnabled != Enabled) return false;
    Spawner.UpdatePolicyNames();
    return true;
}

static final function bool ApplyEnemy(PlayerController PC, SFXPawn LivePawn,
                                      SGIndependentSquadSpawner Spawner, bool Enabled)
{
    local SGEnemyDirector Director;
    local bool Found;
    foreach PC.AllActors(class'SGEnemyDirector', Director)
    {
        if (Director.bDeleteMe) continue;
        if (!Belongs(PC, Director.Owner, Director.Host, LivePawn, Spawner)) continue;
        if (Enabled && Director.IsTimerActive('Step'))
        {
            Found = true;
        }
        else if (!Director.Destroy())
        {
            return false;
        }
    }
    if (!Enabled || Found) return true;
    if (LivePawn == None) return false;
    Director = PC.Spawn(class'SGEnemyDirector', PC);
    if (Director == None) return false;
    Director.Begin(LivePawn);
    return !Director.bDeleteMe && Director.Host == LivePawn && Director.IsTimerActive('Step');
}

static final function bool ApplyTeacher(PlayerController PC, SFXPawn LivePawn,
                                        SGIndependentSquadSpawner Spawner, bool Enabled)
{
    local SGNativeTeacherObserver Obs;
    local bool Found;
    foreach PC.AllActors(class'SGNativeTeacherObserver', Obs)
    {
        if (Obs.bDeleteMe) continue;
        if (!Belongs(PC, Obs.Owner, Obs.Host, LivePawn, Spawner)) continue;
        if (Enabled && Obs.bOpened && Obs.IsTimerActive('Sample'))
        {
            Found = true;
        }
        else if (!Obs.Destroy())
        {
            return false;
        }
    }
    if (!Enabled || Found) return true;
    if (LivePawn == None) return false;
    Obs = class'SGNativeTeacherSession'.static.Start(PC);
    if (Obs == None || !Obs.bOpened || !Obs.IsTimerActive('Sample')) return false;
    Obs.SetOwner(PC);
    return true;
}

public static final function bool Apply(PlayerController PC, int Revision, bool AlliesModel,
                                        bool EnemiesModel, bool CollectTeacher)
{
    local SGHotModeState S;
    local SGIndependentSquadSpawner Spawner;
    local SFXPawn LivePawn;
    local bool AlliesApplied;
    local bool EnemiesApplied;
    local bool TeacherApplied;
    if (Revision < 0 || !PrivateLocal(PC)) return false;
    S = GetModeState(PC, true);
    if (S == None || (S.bHaveOffer && Revision < S.Revision)) return false;
    if (S.bHaveOffer && Revision == S.Revision)
    {
        if (S.bAlliesModel != AlliesModel || S.bEnemiesModel != EnemiesModel ||
            S.bCollectTeacher != CollectTeacher) return false;
        if (S.bApplied) return true;
    }
    else
    {
        S.bHaveOffer = true;
        S.bApplied = false;
        S.Revision = Revision;
        S.bAlliesModel = AlliesModel;
        S.bEnemiesModel = EnemiesModel;
        S.bCollectTeacher = CollectTeacher;
    }
    Spawner = OwnedSpawner(PC);
    LivePawn = SFXPawn(PC.Pawn);
    if (LivePawn != None && (LivePawn.bDeleteMe || LivePawn.Controller != PC ||
        LivePawn.WorldInfo != PC.WorldInfo || LivePawn.bIsDead || !LivePawn.IsA('SFXPawn_PlayerMP'))) LivePawn = None;
    AlliesApplied = ApplyAllies(Spawner, AlliesModel);
    EnemiesApplied = ApplyEnemy(PC, LivePawn, Spawner, EnemiesModel);
    TeacherApplied = ApplyTeacher(PC, LivePawn, Spawner, CollectTeacher);
    S.bApplied = AlliesApplied && EnemiesApplied && TeacherApplied;
    return S.bApplied;
}
