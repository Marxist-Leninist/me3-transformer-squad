class SGNativeTeacherObserver extends Actor;

struct TraceSlot
{
    var SFXPawn P;
    var SFXAI_Core Brain;
    var GameAICommand Prior;
    var string PriorID;
    var float PreT;
    var string Features;
    var GameAICommand Next;
    var float CmdT;
    var Actor Goal;
    var vector Origin;
    var vector Anchor;
    var SFXWeapon Gun;
    var float GunTime;
    var int Shots;
    var bool Pending;
    var SGIndependentSquadHost Driver;
    var SFXWave_Horde NativeWave;
    var int NativeTypeIndex;
};
var TraceSlot Traces[4];
var SFXPawn Host;
var FileWriter Writer;
var string Session;
var int Written;
var float OpenedAt;
var array<string> Logged;
var bool bOpened;
var SGIndependentSquadSpawner Team;
var int EnemyCursor;
var float EnemyRotateAt;

function bool Open(SFXPawn OwnerPawn)
{
    local SGHotBank MatchBank;
    local string MatchPrefix;
    local string Separator;
    local PlayerController PC;
    Host = OwnerPawn;
    PC = PlayerController(Host.Controller);
    Writer = Spawn(class'FileWriter', Self);
    if (Writer == None || !Writer.OpenFile("SGNativeTeacher", 0, "tsv", true, false))
    {
        if (PC != None) PC.ClientMessage("SG native teacher file open failed");
        return false;
    }
    bOpened = true;
    OpenedAt = WorldInfo.GameTimeSeconds;
    MatchBank = class'SGHotBankAccess'.static.FindOrCreate(Self);
    if (MatchBank != None) MatchPrefix = MatchBank.TeacherSessionPrefix(Writer.Filename);
    Session = MatchPrefix $ TimeStamp() $ ":" $ PathName(Self) $ ":" $ Writer.Filename;
    Separator = Chr(9);
    Writer.Logf("schema" $ Separator $ "session" $ Separator $ "seq" $ Separator $ "actor" $ Separator $
        "controller" $ Separator $ "role" $ Separator $ "source" $ Separator $ "pre_t" $ Separator $
        "cmd_t" $ Separator $ "result_t" $ Separator $ "previous_cmd" $ Separator $ "cmd_instance" $
        Separator $ "cmd_class" $ Separator $ "goal" $ Separator $ "host" $ Separator $ "features" $
        Separator $ "label" $ Separator $ "outcome" $ Separator $ "displacement_uu" $ Separator $
        "approach_uu" $ Separator $ "fired" $ Separator $ "pawn_class" $ Separator $
        "controller_class" $ Separator $ "horde_wave" $ Separator $ "stock_enemy_type" $ Separator $
        "stock_archetype" $ Separator $ "native_clean" $ Separator $ "wave_member");
    if (PC != None) PC.ClientMessage("SG native teacher file: " $ Writer.Filename);
    SetTimer(0.25, true, 'Sample');
    return true;
}
// Membership is checked against native wave object identities, across factions.
// This observer never issues an AI command; special powers and animations stay native.
function bool EnemyInfo(SFXPawn P, SFXAI_Core AI, out SFXWave_Horde NativeWave, out int NativeTypeIndex)
{
    local SFXGRI GRI;
    local SFXWave W;
    local SFXWave_Horde Horde;
    local int Index;
    NativeWave = None;
    NativeTypeIndex = -1;
    if (Host == None || Host.Controller == None || P == None || AI == None || P == Host ||
        P.WorldInfo != WorldInfo || AI.WorldInfo != WorldInfo || int(P.Role) != 3 || int(AI.Role) != 3 ||
        P.bDeleteMe || AI.bDeleteMe || P.Health <= 0 || P.bIsDead || P.bIsDowned || AI.bDying ||
        P.Controller != AI || AI.Pawn != P || AI.MyBP != P ||
        P.IsA('SFXPawn_PlayerParty') || P.IsA('SFXPawn_Henchman') || AI.IsA('SFXAI_AutoBot') ||
        P.GetTeamNum() == 255 || P.GetTeamNum() == Host.GetTeamNum() ||
        !AI.IsHostile(Host.Controller) || !class'SGNativeTeacherGuard'.static.Clean(P)) return false;
    GRI = SFXGRI(WorldInfo.GRI);
    if (!class'SGNativeTeacherGuard'.static.HordeOnly(GRI)) return false;
    foreach GRI.WaveCoordinator.ActiveWaves(W)
    {
        Horde = SFXWave_Horde(W);
        Index = class'SGEnemyAdvanceSlot'.static.RosterType(Horde, P);
        if (Index >= 0)
        {
            if (NativeWave != None) return false;
            NativeWave = Horde;
            NativeTypeIndex = Index;
        }
    }
    return NativeWave != None;
}
function bool Enemy(SFXPawn P, SFXAI_Core AI)
{
    local SFXWave_Horde NativeWave;
    local int NativeTypeIndex;
    return EnemyInfo(P, AI, NativeWave, NativeTypeIndex);
}
function SFXPawn NextEnemy()
{
    local SFXGRI GRI;
    local SFXWave W;
    local SFXWave_Horde Horde;
    local array<SFXPawn> Candidates;
    local SFXPawn P;
    local int I;
    GRI = SFXGRI(WorldInfo.GRI);
    if (!class'SGNativeTeacherGuard'.static.HordeOnly(GRI)) return None;
    foreach GRI.WaveCoordinator.ActiveWaves(W)
    {
        Horde = SFXWave_Horde(W);
        if (Horde == None || !Horde.IsActive || Horde.IsLoading) continue;
        for (I = 0; I < Horde.EnemiesSpawned.Length; I++)
        {
            P = SFXPawn(Horde.EnemiesSpawned[I].Enemy);
            if (P != None && Enemy(P, SFXAI_Core(P.Controller)) && Candidates.Find(P) < 0) Candidates.AddItem(P);
        }
    }
    if (Candidates.Length == 0) return None;
    if (EnemyCursor < 0 || EnemyCursor >= Candidates.Length) EnemyCursor = 0;
    P = Candidates[EnemyCursor];
    EnemyCursor++;
    EnemyRotateAt = WorldInfo.GameTimeSeconds + 4.0;
    return P;
}
function bool State(int Slot, SFXPawn P, SFXAI_Core AI, out string Values)
{
    local SFXGRI GRI;
    local Pawn Other;
    local SFXPawn_PlayerParty Ally;
    local SFXPawn_PlayerParty Downed;
    local float Nearest;
    local float DownDist;
    local float ObjDist;
    local bool Op;
    local int Seen;
    local int Foes;
    local float Hit;
    local float Maximum;
    local float Range;
    local float Exposure;
    local int IsDown;
    local int IsOp;
    local int LOS;
    local int Cover;
    if (P == None || P.bDeleteMe || P.Health <= 0 || P.bIsDowned || AI == None || AI.bDeleteMe ||
        AI.MyBP != P || P.Controller != AI || AI.bDying || AI.ObjectiveGoalActor != None || int(AI.Role) != 3) return false;
    GRI = SFXGRI(WorldInfo.GRI);
    Range = VSize(P.Location-Host.Location);
    if (Slot == 3)
    {
        if (!class'SGNativeTeacherGuard'.static.HordeOnly(GRI) || !Enemy(P,AI) || Range > 3000) return false;
        Hit = P.GetCurrentHealth();
        Maximum = P.GetMaxHealth();
        if (Hit <= 0 || Maximum < Hit) return false;
        if (AI.LineOfSightTo(Host)) LOS = 1;
        if (P.IsInCover()) Cover = 1;
        Values = string(Range) $ "," $ LOS $ "," $ (Hit / Maximum) $ "," $ Cover;
        return true;
    }
    if (Team == None || Team.Driver == None || Team.Driver.Rescue == None || Team.Members.Length != 3 ||
        Team.Driver.DistanceScaleUU <= 0 || !Team.Driver.IsNativeTeacherEligible(P) ||
        !class'SGIndependentSquadMovement'.static.WaveState(AI, GRI, Op, ObjDist)) return false;
    Nearest=-1.0;
    DownDist=-1.0;
    foreach WorldInfo.AllPawns(class'SFXPawn_PlayerParty', Ally)
    {
        class'SGIndependentSquadMovement'.static.ConsiderAlly(Ally, AI, Team.Driver.Rescue, Team.Members, Nearest, DownDist, Downed);
    }
    if (Nearest < 0) return false;
    if (Downed != None) { IsDown=1; Nearest=DownDist; }
    if (Op) { IsOp=1; ObjDist=FMin(1.0, ObjDist/Team.Driver.DistanceScaleUU); }
    else ObjDist=1.0;
    foreach WorldInfo.AllPawns(class'Pawn', Other)
    {
        if (Other == None || Other.bDeleteMe || Other.Health <= 0 || Other.Controller == None || !AI.IsHostile(Other.Controller)) continue;
        Foes++;
        if (Other.Controller.LineOfSightTo(P)) Seen++;
    }
    Hit=P.GetCurrentShields(); Maximum=P.GetMaxShields();
    if (Maximum<=0 || Hit<0 || Hit>Maximum) return false;
    if (Foes > 0) Exposure=float(Seen)/float(Foes);
    Values=string(IsDown) $ "," $ FMin(1.0, Sqrt(Nearest)/Team.Driver.DistanceScaleUU) $ "," $ IsOp $ "," $ ObjDist $
        "," $ FMin(1.0, Range/Team.Driver.DistanceScaleUU) $ "," $ Exposure $ "," $ (Hit/Maximum) $ ",1";
    return true;
}
function Emit(int Slot, float Now)
{
    local string S;
    local string RoleText;
    local string Label;
    local string Outcome;
    local name Kind;
    local float Moved;
    local float Approach;
    local int Fired;
    local TraceSlot T;
    local SFXWave_Horde NativeWave;
    local int NativeTypeIndex;
    local string WaveName;
    local string EnemyType;
    local string Archetype;
    local int WaveMember;
    T=Traces[Slot];
    if (!class'SGNativeTeacherGuard'.static.Clean(T.P)) return;
    WaveName = "None"; EnemyType = "None"; Archetype = "None";
    if (Slot == 3)
    {
        if (!EnemyInfo(T.P, T.Brain, NativeWave, NativeTypeIndex) ||
            NativeWave != T.NativeWave || NativeTypeIndex != T.NativeTypeIndex) return;
        WaveName = PathName(NativeWave);
        EnemyType = string(NativeWave.EnemyList[NativeTypeIndex].EnemyType);
        Archetype = NativeWave.EnemyList[NativeTypeIndex].EnemyArchetypeName;
        WaveMember = 1;
    }
    if (Logged.Find(PathName(T.Next)) >= 0) return;
    Logged.AddItem(PathName(T.Next));
    Kind=T.Next.Class.Name;
    S=Chr(9);
    RoleText="ally";
    if (Slot == 3) RoleText="enemy";
    Moved=VSize(T.P.Location-T.Origin);
    Approach=VSize(T.Anchor-T.Origin)-VSize(T.Anchor-T.P.Location);
    if (T.Gun != None && T.Gun == T.P.Weapon && T.Gun.Instigator == T.P &&
        (T.Gun.LastFireTime > T.GunTime || T.P.ShotCount > T.Shots)) Fired=1;
    Label="unlabeled"; Outcome="observed";
    if ((Kind == 'SFXAICmd_MoveToGoal' || (Slot == 3 && Kind == 'SFXAICmd_MoveToMeleeRange')) &&
        T.Goal == Host && ((Kind == 'SFXAICmd_MoveToGoal' && T.Brain.MoveGoal == Host) ||
                (Kind == 'SFXAICmd_MoveToMeleeRange' && SFXAICmd_MoveToMeleeRange(T.Next).MeleeTarget == Host)) && Moved >= 30.0 && Approach >= 20.0)
    {
        Outcome="moved_toward_host"; Label="follow"; if (Slot == 3) Label="advance";
    }
    else if (Kind == 'SFXAICmd_FireWeapon' && Fired == 1 && Moved <= 30.0)
    {
        Outcome="fired_in_place"; Label="hold"; if (Slot == 3) Label="native";
    }
    Written++;
    Writer.Logf("sg-native-teacher-v2" $ S $ Session $ S $ Written $ S $ PathName(T.P) $ S $ PathName(T.Brain) $
        S $ RoleText $ S $ "stock_ai" $ S $ T.PreT $ S $ T.CmdT $ S $ Now $ S $ T.PriorID $ S $ PathName(T.Next) $
        S $ Kind $ S $ PathName(T.Goal) $ S $ PathName(Host) $ S $ T.Features $ S $ Label $ S $ Outcome $
        S $ Moved $ S $ Approach $ S $ Fired $ S $ PathName(T.P.Class) $ S $ PathName(T.Brain.Class) $
        S $ WaveName $ S $ EnemyType $ S $ Archetype $ S $ 1 $ S $ WaveMember);
}
function Track(int Slot, SFXPawn P)
{
    local TraceSlot Empty;
    local SFXAI_Core Brain;
    local GameAICommand Active;
    local Actor Goal;
    local string Values;
    local float Now;
    local SGIndependentSquadHost Driver;
    local SFXWave_Horde NativeWave;
    local int NativeTypeIndex;
    if (P != None) Brain=SFXAI_Core(P.Controller);
    if (!State(Slot, P, Brain, Values)) { Traces[Slot]=Empty; return; }
    if (Slot < 3) Driver=Team.Driver;
    else if (!EnemyInfo(P, Brain, NativeWave, NativeTypeIndex)) { Traces[Slot]=Empty; return; }
    Active=Brain.GetActiveCommand();
    Now=WorldInfo.GameTimeSeconds;
    if (Traces[Slot].P != P || Traces[Slot].Brain != Brain || Traces[Slot].Driver != Driver ||
        (Slot == 3 && (Traces[Slot].NativeWave != NativeWave || Traces[Slot].NativeTypeIndex != NativeTypeIndex)))
        Traces[Slot]=Empty;
    if (Traces[Slot].Pending)
    {
        if (Active == Traces[Slot].Next && Now >= Traces[Slot].CmdT + 0.75 && Now <= Traces[Slot].CmdT + 2.0)
        {
            Emit(Slot, Now);
            Traces[Slot].Pending=false;
        }
        if (Active != Traces[Slot].Next || Now > Traces[Slot].CmdT+2.0) Traces[Slot].Pending=false;
        if (Traces[Slot].Pending) return;
        // Do not synthesize a prior snapshot for a transition during the outcome window.
        Traces[Slot]=Empty;
    }
    if (Traces[Slot].P == P && Active != None && Active != Traces[Slot].Prior &&
        Now > Traces[Slot].PreT && Now <= Traces[Slot].PreT+0.75 && Active.Outer == Brain)
    {
        Goal=Brain.MoveGoal;
        if (Active.Class.Name == 'SFXAICmd_MoveToMeleeRange') Goal=SFXAICmd_MoveToMeleeRange(Active).MeleeTarget;
        if (Active.Class.Name == 'SFXAICmd_FireWeapon') Goal=Brain.FireTarget;
        Traces[Slot].Pending=true; Traces[Slot].Next=Active; Traces[Slot].CmdT=Now;
        Traces[Slot].Goal=Goal; Traces[Slot].Origin=P.Location;
        if (Goal != None) { Traces[Slot].Anchor=Goal.Location; }
        else { Traces[Slot].Anchor=P.Location; }
        Traces[Slot].Gun=SFXWeapon(P.Weapon); Traces[Slot].Shots=P.ShotCount;
        if (Traces[Slot].Gun != None) Traces[Slot].GunTime=Traces[Slot].Gun.LastFireTime;
        return;
    }
    Traces[Slot].P=P; Traces[Slot].Brain=Brain; Traces[Slot].Driver=Driver;
    Traces[Slot].Prior=Active; Traces[Slot].PriorID=PathName(Active); Traces[Slot].PreT=Now;
    Traces[Slot].Features=Values;
    Traces[Slot].NativeWave=NativeWave; Traces[Slot].NativeTypeIndex=NativeTypeIndex;
}
function Sample()
{
    local SFXPawn H;
    local SFXPawn P;
    local int Slot;
    local SGIndependentSquadSpawner T;
    if (!bOpened || Written >= 4096 || WorldInfo.GameTimeSeconds-OpenedAt >= 1800.0 || !class'SGIndependentSquadSpawner'.static.LocalPrivateHost(Self,H) || H!=Host)
    { Destroy(); return; }
    Team=None;
    foreach AllActors(class'SGIndependentSquadSpawner', T)
    { if (!T.bDeleteMe && T.HostPawn == H && T.Driver != None && T.Members.Length == 3) { Team=T; break; } }
    for (Slot=0; Slot<3;Slot++) { P=None; if (Team!=None) P=Team.Members[Slot]; Track(Slot,P); }
    P=Traces[3].P;
    if (P==None || P.bDeleteMe || P.Health<=0 || !Enemy(P,SFXAI_Core(P.Controller)) ||
        (!Traces[3].Pending && WorldInfo.GameTimeSeconds >= EnemyRotateAt))
    {
        P=NextEnemy();
    }
    Track(3,P);
}
public event function Destroyed()
{
    ClearTimer('Sample');
    if (Writer != None) { if (bOpened) { Writer.Logf("#closed" $ Chr(9) $ Written $ Chr(9) $ WorldInfo.GameTimeSeconds); Writer.CloseFile(); } Writer.Destroy(); }
    Super.Destroyed();
}
defaultproperties
{
    bHidden=true
    bCollideActors=false
    bBlockActors=false
    RemoteRole=ENetRole.ROLE_None
}
