class SGIndependentSquadRescue extends Actor;

var SGHotBank ModelBank;
var SFXPawn Host;
var PlayerController LocalHostPC;
var byte OriginalHostTeam;
var array<SFXPawn> Members;
struct RescueSlot
{
    var SFXAI_Core Bot;
    var SFXPawn_PlayerParty Target;
    var GameAICommand MoveCommand;
    var BioCustomAction NativeChannel;
    var float CompleteAt;
    var bool bStarted;
    var bool bOwnedChannel;
    var bool bAwaitingRecovery;
    var float Deadline;
    var float RetryAfter;
    var float Confidence;
    var int Attempts;
    var int Started;
    var int ReturnedToStanding;
    var string LastResult;
};
var RescueSlot Slots[3];

public final function bool Initialize(SFXPawn LocalHost, array<SFXPawn> Enrolled)
{
    local int I;
    if (Host != None || int(Role) != 3 || LocalHost == None || LocalHost.WorldInfo != WorldInfo ||
        LocalHost.Controller == None || !LocalHost.Controller.IsLocalPlayerController() || Enrolled.Length != 3)
    {
        return false;
    }
    for (I = 0; I < 3; I++)
    {
        if (Enrolled[I] == None || Enrolled[I] == LocalHost || Enrolled.Find(Enrolled[I]) != I ||
            Enrolled[I].WorldInfo != WorldInfo || SFXAI_Core(Enrolled[I].Controller) == None)
        {
            return false;
        }
    }
    ModelBank = class'SGHotBankAccess'.static.FindOrCreate(Self);
    Host = LocalHost;
    LocalHostPC = PlayerController(LocalHost.Controller);
    OriginalHostTeam = LocalHost.GetTeamNum();
    Members = Enrolled;
    return true;
}

function bool ActiveMatch()
{
    local SFXGRI GRI;
    local SFXTelemetryGameSession Session;
    if (WorldInfo == None || WorldInfo.bIsLobbyLevel || int(Role) != 3 ||
        LocalHostPC == None || LocalHostPC.bDeleteMe || LocalHostPC.WorldInfo != WorldInfo ||
        !LocalHostPC.IsLocalPlayerController() || WorldInfo.GetALocalPlayerController() != LocalHostPC)
    {
        return false;
    }
    GRI = SFXGRI(WorldInfo.GRI);
    Session = class'SFXTelemetry'.static.GetInstanceGameSession();
    return GRI != None && GRI.bMultiplayer && !GRI.IsGameOver() &&
        GRI.WaveCoordinator != None && !GRI.WaveCoordinator.WavesAreLoading &&
        Session != None && Session.bPrivateGame;
}

function bool EligibleTarget(SFXPawn_PlayerParty Target)
{
    local class<SFXDamageType> Cause;
    if (Target == None || !Target.IsA('SFXPawn_PlayerMP') || Target.WorldInfo != WorldInfo ||
        Target.bDeleteMe || Target.bIsDead || !Target.bIsDowned ||
        Target.GetTeamNum() != OriginalHostTeam || Target.Controller == None)
    {
        return false;
    }
    if (Target != Host && Members.Find(Target) < 0 &&
        !Target.Controller.IsA('SFXPlayerControllerMP')) { return false; }
    Cause = class<SFXDamageType>(Target.KilledByDamageType);
    return (Cause == None || !Cause.default.bMPKillDamage) && Target.fReviveRange > 0;
}

function bool ReadyRescuer(int I, SFXAI_Core Bot)
{
    return I >= 0 && I < Members.Length && Bot != None && !Bot.bDeleteMe && !Bot.bDying &&
        Bot.WorldInfo == WorldInfo && Members[I] != None && !Members[I].bDeleteMe &&
        Members[I].Controller == Bot && Bot.MyBP == Members[I] &&
        Members[I].GetTeamNum() == OriginalHostTeam && Members[I].Health > 0 &&
        !Members[I].bIsDowned && !Members[I].bIsDead && Bot.ObjectiveGoalActor == None &&
        Members[I].IsA('SFXPawn_PlayerMP');
}

public final function bool HasRescue(SFXAI_Core Bot)
{
    local int I;
    if (Bot == None) { return false; }
    for (I = 0; I < Members.Length; I++)
    {
        if (Slots[I].Bot == Bot && Slots[I].Target != None) { return true; }
    }
    return false;
}

public final function bool CanSelectTarget(SFXPawn_PlayerParty Target)
{
    local int J;
    if (LocalHostPC == None || !EligibleTarget(Target) || Target.bBeingRevived) { return false; }
    for (J = 0; J < Members.Length; J++) { if (Slots[J].Target == Target) { return false; } }
    return true;
}

public final function bool Request(SFXAI_Core Bot, SFXPawn_PlayerParty Target, int ModelAction, float ModelConfidence)
{
    local int I;
    local SFXPawn_PlayerParty Standing;
    local float StopRange;
    local GameAICommand Before;
    if (Bot == None || ModelAction != 2 || ModelConfidence < 0 || ModelConfidence > 1 ||
        !ActiveMatch() || !CanSelectTarget(Target))
    {
        return false;
    }
    I = Members.Find(SFXPawn(Bot.MyBP));
    if (!ReadyRescuer(I, Bot) || Slots[I].Target != None || WorldInfo.GameTimeSeconds < Slots[I].RetryAfter) { return false; }
    Standing = SFXPawn_PlayerParty(Members[I]);
    if (Target == Standing || Standing == None) { return false; }
    Slots[I].Bot = Bot;
    Slots[I].Target = Target;
    Slots[I].Confidence = ModelConfidence;
    Slots[I].Attempts++;
    Slots[I].LastResult = "approaching";
    Slots[I].Deadline = WorldInfo.GameTimeSeconds + 15.0;
    StopRange = FMin(120.0, Target.fReviveRange * 0.45);
    if (VSize(Target.Location - Standing.Location) > StopRange || !Bot.LineOfSightTo(Target))
    {
        Before = Bot.GetActiveCommand();
        if (!class'SFXAICmd_MoveToGoal'.static.MoveToGoal(Bot, Target, StopRange, false, true, false))
        {
            Finish(I, "approach rejected");
            return false;
        }
        if (Bot.GetActiveCommand() != Before && Bot.GetActiveCommand() != None &&
            Bot.GetActiveCommand().IsA('SFXAICmd_MoveToGoal') && Bot.MoveGoal == Target)
        {
            Slots[I].MoveCommand = Bot.GetActiveCommand();
        }
    }
    if (!IsTimerActive('MonitorRescues')) { SetTimer(0.2, true, 'MonitorRescues'); }
    return true;
}

function CancelMove(int I)
{
    local SFXAI_Core Bot;
    Bot = Slots[I].Bot;
    if (Slots[I].MoveCommand != None && Bot != None && !Bot.bDeleteMe &&
        Bot.MoveGoal == Slots[I].Target && Bot.GetActiveCommand() == Slots[I].MoveCommand)
    {
        Bot.AbortCommand(Slots[I].MoveCommand, None);
    }
    Slots[I].MoveCommand = None;
}

function Finish(int I, string Reason)
{
    local SFXPawn_PlayerParty Standing;
    Standing = SFXPawn_PlayerParty(Members[I]);
    if (Standing != None && !Standing.bDeleteMe && Standing.Controller == Slots[I].Bot &&
        Slots[I].bStarted && Standing.CurrentCustomAction == 5 && Standing.SyncPawn == Slots[I].Target)
    {
        Standing.TerminateCurrentCustomAction();
        if (Slots[I].Target != None && !Slots[I].Target.bDeleteMe &&
            !Slots[I].Target.bIsDowned && !Slots[I].Target.bIsDead)
        {
            // Native interruption restores the use prompt while the target is
            // presumed down. A self-revive can already have cleared that state.
            Slots[I].Target.EnableUsage(false);
        }
    }
    CancelMove(I);
    Slots[I].LastResult = Reason;
    Slots[I].RetryAfter = WorldInfo.GameTimeSeconds + 2.0;
    Slots[I].Target = None;
    Slots[I].NativeChannel = None;
    Slots[I].CompleteAt = 0;
    Slots[I].Bot = None;
    Slots[I].bStarted = false;
    Slots[I].bOwnedChannel = false;
    Slots[I].bAwaitingRecovery = false;
}

// The original kit schedules Resurrect on the action object. That method
// assumes BioPlayerController as its final caller, even for an AI pawn.
// Leave the engine's standing/downed animation, firing/motion interrupts,
// bleedout pause, interaction lock and HUD intact; take only its finish timer.
function bool BindFinishTimer(int I, SFXPawn_PlayerParty Standing, SFXPawn_PlayerParty Target)
{
    local BioCustomAction Action;
    local float Rate;
    local float Elapsed;
    if (Standing.CurrentCustomAction != 5 || Standing.SyncPawn != Target ||
        !Target.bBeingRevived || !Standing.GetCurrentCustomAction(Action) || Action == None ||
        !Action.IsA('SFXCustomAction_Revive') || !Standing.IsTimerActive('Resurrect', Action)) { return false; }
    Rate = Standing.GetTimerRate('Resurrect', Action);
    Elapsed = Standing.GetTimerCount('Resurrect', Action);
    if (Rate <= 0 || Rate > 15.0 || Elapsed < 0 || Elapsed > Rate) { return false; }
    Standing.ClearTimer('Resurrect', Action);
    Slots[I].NativeChannel = Action;
    Slots[I].bOwnedChannel = true;
    Slots[I].CompleteAt = WorldInfo.GameTimeSeconds + Rate - Elapsed;
    Slots[I].Deadline = Slots[I].CompleteAt + 2.0;
    Slots[I].Started++;
    Slots[I].LastResult = "native channel active";
    return true;
}

// Release the native interaction while the target is still down so even a
// rejected stock resurrection leaves the original bleedout and use state intact.
function CompleteNativeRevive(int I, SFXPawn_PlayerParty Standing, SFXPawn_PlayerParty Target)
{
    local SFXGRI GRI;
    local float HealthReturn;
    local bool Restored;
    GRI = SFXGRI(WorldInfo.GRI);
    if (GRI == None || GRI.DifficultyHandler == None) { Finish(I, "game has no revive difficulty setting"); return; }
    HealthReturn = GRI.DifficultyHandler.GetFloat('ReviveHealthReturn', 'MPGlobal');
    if (HealthReturn <= 0) { Finish(I, "game has no valid revival health setting"); return; }
    Standing.TerminateCurrentCustomAction();
    Slots[I].bStarted = false;
    Restored = Target.Resurrect(HealthReturn, false);
    if (!Restored || Target.bIsDead)
    {
        Finish(I, "stock target rejected resurrection");
        return;
    }
    Target.Reviver = Standing;
    GRI.TriggerVocalizationEvent(135, Target, Standing,,, true);
    if (Target.PlayerReplicationInfo != None && Standing.PlayerReplicationInfo != None)
    {
        Target.SetTimer(0.2, false, 'PlayerRevivedMessage');
    }
    Slots[I].bAwaitingRecovery = true;
    Slots[I].Deadline = WorldInfo.GameTimeSeconds + 8.0;
    Slots[I].LastResult = "stock resurrection returned true; waiting for recovery animation";
}

function Advance(int I)
{
    local SFXPawn_PlayerParty Target;
    local SFXPawn_PlayerParty Standing;
    local SFXAI_Core Bot;
    local float Range;
    local BioCustomAction Active;
    Target = Slots[I].Target;
    Bot = Slots[I].Bot;
    if (!ActiveMatch() || Target.bDeleteMe || Target.bIsDead ||
        Target.WorldInfo != WorldInfo || Target.GetTeamNum() != OriginalHostTeam)
    {
        Finish(I, "match or pawn no longer eligible");
        return;
    }
    if (Slots[I].bAwaitingRecovery)
    {
        if (WorldInfo.GameTimeSeconds > Slots[I].Deadline)
        {
            Finish(I, "stock revive returned true; stable recovery unconfirmed");
        }
        else if (Target.Health > 0 && !Target.bIsDowned && !Target.IsInState('Downed') &&
                 !Target.IsInState('InRagdoll') && !Target.IsInState('RagdollRecovery'))
        {
            Slots[I].ReturnedToStanding++;
            Finish(I, "verified stock resurrection and recovery from downed/ragdoll states");
        }
        return;
    }
    if (!ReadyRescuer(I, Bot)) { Finish(I, "rescuer no longer standing or owned"); return; }
    Standing = SFXPawn_PlayerParty(Members[I]);
    if (!Target.bIsDowned)
    {
        Finish(I, "target recovered independently");
        return;
    }
    if (!EligibleTarget(Target) || (!Slots[I].bStarted && Target.bBeingRevived) ||
        WorldInfo.GameTimeSeconds > Slots[I].Deadline)
    {
        Finish(I, "native eligibility changed or request timed out");
        return;
    }
    Range = VSize(Target.Location - Standing.Location);
    if (Slots[I].bStarted)
    {
        if (Standing.CurrentCustomAction != 5 || Standing.SyncPawn != Target ||
            Standing.IsFiring() || Range > Target.fReviveRange || !Bot.LineOfSightTo(Target))
        {
            Finish(I, "native channel interrupted");
            return;
        }
        if (!Slots[I].bOwnedChannel)
        {
            BindFinishTimer(I, Standing, Target);
            return;
        }
        if (!Target.bBeingRevived || !Standing.GetCurrentCustomAction(Active) ||
            Active == None || Active != Slots[I].NativeChannel)
        {
            Finish(I, "original native channel changed");
            return;
        }
        if (WorldInfo.GameTimeSeconds >= Slots[I].CompleteAt) { CompleteNativeRevive(I, Standing, Target); }
        return;
    }
    if (Range > FMin(150.0, Target.fReviveRange) || !Bot.LineOfSightTo(Target)) { return; }
    if (Standing.CurrentCustomAction != 0) { return; }
    CancelMove(I);
    Target.Used(Standing);
    if (Standing.CurrentCustomAction != 5 || Standing.SyncPawn != Target)
    {
        Finish(I, "stock revive action declined");
        return;
    }
    Slots[I].bStarted = true;
    Slots[I].LastResult = "waiting for the stock revive timer";
    Slots[I].Deadline = WorldInfo.GameTimeSeconds + 0.5;
    BindFinishTimer(I, Standing, Target);
}

public final function MonitorRescues()
{
    local int I;
    local bool AnyPending;
    for (I = 0; I < Members.Length; I++)
    {
        if (Slots[I].Target != None) { Advance(I); }
        if (Slots[I].Target != None) { AnyPending = true; }
    }
    if (!AnyPending) { ClearTimer('MonitorRescues'); }
}

public final function CancelAll()
{
    local int I;
    ClearTimer('MonitorRescues');
    for (I = 0; I < Members.Length; I++)
    {
        if (Slots[I].Target != None) { Finish(I, "rescue cancelled"); }
    }
}

public final function string Describe(SFXPawn Member)
{
    local int I;
    I = Members.Find(Member);
    if (I < 0 || Member == None) { return "rescue unavailable"; }
    return "rescue requests=" $ Slots[I].Attempts $ " channels=" $ Slots[I].Started $
        " verifiedResurrections=" $ Slots[I].ReturnedToStanding $ " last=" $ Slots[I].LastResult;
}

public event function Destroyed()
{
    CancelAll();
    Super.Destroyed();
}

defaultproperties
{
    RemoteRole=ENetRole.ROLE_None
    bHidden=true
    bCollideActors=false
    bBlockActors=false
}
