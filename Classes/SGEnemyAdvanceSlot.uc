class SGEnemyAdvanceSlot extends Object;

var SFXPawn Soldier;
var SFXAI_Core AI;
var SFXPawn Target;
var SFXWave_Horde Wave;
var SFXWave_Operation Operation;
var Actor ProtectedTarget;
var int TypeIndex;
var SGEnemyBoundedAdvance OwnedMove;
var string OnlineInputs;
var int OnlineId;
var vector StartPosition;
var vector StartGoal;
var float IssuedAt;
var float Deadline;
var int Generation;
var string ModelDigest;
var string WireAdler;
var string InitialCommand;
var int Serial;
var float Confidence;
var bool Observed;

// Every enrolled pawn must be present by object identity in the native wave's own list.
static final function int RosterType(SFXWave_Horde W, SFXPawn P)
{
    local int I;
    local int Index;
    if (W == None || !W.IsActive || W.IsLoading || P == None) return -1;
    for (I = 0; I < W.EnemiesSpawned.Length; I++)
    {
        if (W.EnemiesSpawned[I].Enemy == P)
        {
            Index = W.EnemiesSpawned[I].IndexInEnemyList;
            if (Index >= 0 && Index < W.EnemyList.Length && W.EnemyList[Index].EnemyType != 'None') return Index;
        }
    }
    return -1;
}

// The stock coordinator loads a combat Horde and may add one operation beside it.
// Only known operations with an identifiable, stable goal admit other horde pawns.
static final function bool CombatScope(SFXGRI GRI, SFXPawn Candidate,
                                       out SFXWave_Operation Op, out Actor Protected)
{
    local SFXWave W;
    local SFXWave_Horde Horde;
    local SFXOperationObjective Obj;
    local SFXObjective_AssassinationBase Hunt;
    local Actor A;
    local int ActiveGoals;
    Op = None;
    Protected = None;
    if (GRI == None || !GRI.bMultiplayer || GRI.IsGameOver() || GRI.WaveCoordinator == None ||
        GRI.WaveCoordinator.WavesAreLoading) return false;
    foreach GRI.WaveCoordinator.ActiveWaves(W)
    {
        if (W == None || W.IsLoading) return false;
        if (!W.IsActive) continue;
        if (SFXWave_Horde(W) != None)
        {
            if (Horde != None) return false;
            Horde = SFXWave_Horde(W);
        }
        else
        {
            if (Op != None || SFXWave_Operation(W) == None) return false;
            Op = SFXWave_Operation(W);
        }
    }
    if (Horde == None) return false;
    if (Op == None) return !GRI.IsOperationWave();
    if (Op.Class != class'SFXEngagement_Annex' && Op.Class != class'SFXEngagement_Disarm' &&
        Op.Class != class'SFXEngagement_Retrieve' && Op.Class != class'SFXEngagement_Assassination') return false;
    if (Op.ObjectiveActors.Length == 0) return false;
    foreach Op.ObjectiveActors(A)
    {
        Obj = SFXOperationObjective(A);
        if (A == None || A.bDeleteMe || Obj == None || Obj.OwnerWave != Op) return false;
        if (Candidate != None && (A == Candidate || A.Owner == Candidate || A.Base == Candidate ||
            A.Instigator == Candidate || Candidate.Base == A)) return false;
        if (Obj.bActivated) { ActiveGoals++; if (Protected == None) Protected = A; }
    }
    if (SFXEngagement_Assassination(Op) != None)
    {
        Hunt = SFXEngagement_Assassination(Op).GetAssassinationObjective();
        if (Hunt == None || Hunt.CurrentTarget == None || Hunt.CurrentTarget.bDeleteMe ||
            Hunt.CurrentTarget.bIsDead || Hunt.CurrentTarget.bIsDowned ||
            RosterType(Horde, SFXPawn(Hunt.CurrentTarget)) < 0 || Candidate == Hunt.CurrentTarget) return false;
        Protected = Hunt.CurrentTarget;
        return true;
    }
    if (SFXEngagement_Disarm(Op) != None)
    {
        Protected = SFXEngagement_Disarm(Op).ActiveBomb;
        return Protected != None && !Protected.bDeleteMe && SFXOperationObjective(Protected).bActivated;
    }
    return ActiveGoals > 0;
}

static final function bool MobileHostile(SFXPawn P, SFXAI_Core Brain, SFXPawn Host, optional bool Moving)
{
    if (P == None || Brain == None || Host == None || Host.Controller == None ||
        P.WorldInfo != Host.WorldInfo || Brain.WorldInfo != Host.WorldInfo || int(P.Role) != 3 ||
        P.bDeleteMe || Brain.bDeleteMe || Host.bDeleteMe || P.bIsDead || P.bIsDowned ||
        P.bSleeping || P.Health <= 0 || !P.bCanWalk || P.GroundSpeed <= 0.0 ||
        (int(P.Physics) != 1 && !(Moving && P.Physics == EPhysics.PHYS_PathApproximation && P.LastPhysicsSetter == Brain)) || P.DrivenVehicle != None || P.DrivenAtlas != None ||
        P.IsA('SFXPawn_PlayerParty') || P.IsA('SFXPawn_Henchman') || Brain.IsA('SFXAI_AutoBot') ||
        Brain.Pawn != P || P.Controller != Brain || Brain.MyBP != P || Brain.bDying ||
        Brain.DriveTarget != None || Brain.ObjectiveGoalActor != None ||
        P.CurrentCustomAction != 0 || P.SyncPawn != None || Brain.PendingCommand != None ||
        int(Brain.GetCurrentKismetOrder()) != 0 || !Brain.bAllowCombatTransitions ||
        Brain.m_nEnabledFlags != 0 || P.GetTeamNum() == 255 || Host.GetTeamNum() == P.GetTeamNum()) return false;
    return Brain.IsHostile(Host.Controller);
}

static final function bool CanStart(SFXAI_Core Brain)
{
    local SFXAICommand Cmd;
    if (Brain.MoveGoal != None || Brain.FindCommandOfClass(class'SFXAICmd_MoveToGoal') != None ||
        Brain.IgnoreTimeTransitions()) return false;
    Cmd = SFXAICommand(Brain.GetActiveCommand());
    if (Cmd == None) return Brain.CommandList == None && Brain.IsInState('Idle');
    if (Cmd != Brain.CommandList || !Cmd.CanInterruptCurrentCommand() ||
        !Cmd.AllowTransitionTo(class'SFXAICmd_MoveToGoal')) return false;
    // The stock root command must be a known ordinary cover/horde posture.
    // Special attack, boss, power, reaction or deployment commands outside these roots yield.
    return Cmd.Class == Brain.DefaultCommand && (Cmd.IsA('SFXAICmd_Base_Cover') ||
        Cmd.Class.Name == 'SFXAICmd_Base_HordeApproach');
}

public final function bool Issue(SFXWave_Horde W, int Index, SFXPawn P, SFXAI_Core Brain,
                                  SFXPawn Host, SGHotBank Bank, float Score, int IssueSerial)
{
    local SGEnemyBoundedAdvance Cmd;
    if (Bank == None || Bank.bDeleteMe || !MobileHostile(P, Brain, Host) ||
        !CombatScope(SFXGRI(Host.WorldInfo.GRI), P, Operation, ProtectedTarget) ||
        RosterType(W, P) != Index || !CanStart(Brain)) return false;
    Cmd = new (Brain) class'SGEnemyBoundedAdvance';
    if (Cmd == None || !class'SGNativeTeacherGuard'.static.Mark(P)) return false;
    InitialCommand = PathName(Brain.GetActiveCommand());
    Brain.MoveGoal = Host;
    Brain.MoveOffset = 180.0;
    Cmd.m_bAllowedToFire = true;
    Cmd.m_bUsePartialPaths = true;
    Cmd.m_bRotateBeforeMoving = false;
    Cmd.m_bMovingToFireTarget = Brain.FireTarget == Host;
    StartPosition = P.Location;
    StartGoal = Host.Location;
    Cmd.StopAt = Host.WorldInfo.GameTimeSeconds + 2.0;
    Brain.PushCommand(Cmd);
    if (Brain.GetActiveCommand() != Cmd || Brain.FindCommandOfClass(class'SGEnemyBoundedAdvance') != Cmd)
    {
        Cmd.bWithdrawn = true;
        if (Brain.GetActiveCommand() == Cmd) Brain.AbortCommand(Cmd);
        if (Brain.MoveGoal == Host && Brain.FindCommandOfClass(class'SFXAICmd_MoveToGoal') == None)
        {
            Brain.MoveGoal = None;
            Brain.MoveOffset = 0.0;
        }
        return false;
    }
    Soldier = P;
    AI = Brain;
    Target = Host;
    Wave = W;
    TypeIndex = Index;
    OwnedMove = Cmd;
    Serial = IssueSerial;
    Confidence = Score;
    IssuedAt = Host.WorldInfo.GameTimeSeconds;
    Deadline = IssuedAt + 2.0;
    Generation = Bank.ActiveGeneration;
    ModelDigest = "4e8701901ef3f129f67b9cbbd594b596bc5860019a0a63151dd19f2cbc32eeb5";
    WireAdler = "baked";
    if (Bank.Active != None) { ModelDigest = Bank.Active.EnemyDigest; WireAdler = Bank.Active.EnemyWireAdler; }
    Observed = false;
    return true;
}

public final function bool StillOwned()
{
    local Actor CurrentProtected;
    local SFXWave_Operation CurrentOperation;
    return OwnedMove != None && MobileHostile(Soldier, AI, Target, true) && RosterType(Wave, Soldier) == TypeIndex &&
        CombatScope(SFXGRI(Target.WorldInfo.GRI), Soldier, CurrentOperation, CurrentProtected) &&
        CurrentOperation == Operation && CurrentProtected == ProtectedTarget &&
        AI.GetActiveCommand() == OwnedMove && AI.MoveGoal == Target;
}

public final function Release()
{
    if (OwnedMove != None) OwnedMove.bWithdrawn = true;
    if (AI != None && !AI.bDeleteMe && OwnedMove != None && AI.GetActiveCommand() == OwnedMove)
    {
        AI.AbortCommand(OwnedMove);
        if (AI.MoveGoal == Target && AI.FindCommandOfClass(class'SFXAICmd_MoveToGoal') == None &&
            int(AI.GetCurrentKismetOrder()) == 0)
        {
            AI.MoveGoal = None;
            AI.MoveOffset = 0.0;
        }
    }
    OnlineId = 0;
    OwnedMove = None;
    Soldier = None;
    AI = None;
    Target = None;
    Wave = None;
    Operation = None;
    ProtectedTarget = None;
}
