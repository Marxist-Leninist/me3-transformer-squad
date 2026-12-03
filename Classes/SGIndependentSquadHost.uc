class SGIndependentSquadHost extends Actor;

// One driver per private match. Bind only the three friendly mod pawns that
// were requested for this session. The operator may enable or disable orders
// after binding. Disabling does not destroy pawns or clear native AI commands.
var SFXPawn HostPawn;
var PlayerController HostController;
var byte HostTeam;
var array<SFXPawn> Squad;
var float NextDecisionTime[3];
var float DistanceScaleUU;
var float ArrivalRadiusUU;
var bool bOrdersEnabled;
var bool bModelOrdersEverEnabled;
var SGIndependentSquadRescue Rescue;
var SGSquadObjectives Objectives;
var FileWriter EvidenceWriter;
var bool bEvidenceOpenFailed;
var SFXPawn OffPawn;
var SFXAI_Core OffController;
var float LastOffRow;
struct MoveObservation
{
    var int Count;
    var int ModelCount;
    var int RuleCount;
    var string Source;
    var string Inputs;
    var int OnlineId;
    var SFXPawn OnlineActor;
    var SFXAI_Core OnlineAI;
    var int Action;
    var name TargetName;
    var Actor Target;
    var GameAICommand Command;
    var string PreviousCommandPath;
    var string CommandPath;
    var string TargetPath;
    var string Digest;
    var string Wire;
    var int Generation;
    var int NativeRecoveriesAtIssue;
    var int WaveAtIssue;
    var bool bSampleRecorded;
    var bool bRecoveryRecorded;
    var string AnchorRole;
    var float Confidence;
    var float IssuedTime;
    var vector InitialBot;
    var vector InitialAnchor;
    var float SampleTime;
    var float Displacement;
    var float FixedAnchorProgress;
};
var MoveObservation Observations[3];
var MoveObservation OffStart;

public final function bool BindSquad(SFXPawn Host, array<SFXPawn> Members,
                                     float DistanceScale, float ArrivalRadius)
{
    local int Index;
    local SFXAI_Core Bot;

    if (int(Role) != 3 || HostPawn != None || Host == None ||
        Host.WorldInfo != WorldInfo || Host.Controller == None ||
        !Host.Controller.IsLocalPlayerController() ||
        Members.Length != 3 || DistanceScale <= 0 || ArrivalRadius <= 0 ||
        ArrivalRadius >= DistanceScale)
    {
        return false;
    }
    for (Index = 0; Index < Members.Length; Index++)
    {
        if (Members[Index] == None || Members[Index] == Host ||
            Members[Index].bDeleteMe || Members[Index].WorldInfo != WorldInfo ||
            Members.Find(Members[Index]) != Index)
        {
            return false;
        }
        Bot = SFXAI_Core(Members[Index].Controller);
        if (Bot == None || Bot.MyBP != Members[Index])
        {
            return false;
        }
    }

    Rescue = Spawn(class'SGIndependentSquadRescue', Self);
    if (Rescue == None || !Rescue.Initialize(Host, Members))
    {
        if (Rescue != None) { Rescue.Destroy(); Rescue = None; }
        return false;
    }
    HostPawn = Host;
    HostController = PlayerController(Host.Controller);
    HostTeam = Host.GetTeamNum();
    Squad = Members;
    Objectives = Spawn(class'SGSquadObjectives', Self);
    if (Objectives != None && !Objectives.Initialize(HostController, Squad))
    {
        Objectives.Destroy();
        Objectives = None;
    }
    DistanceScaleUU = DistanceScale;
    ArrivalRadiusUU = ArrivalRadius;
    SetTimer(3.0, true, 'ObserveOffMode');
    return true;
}

// Replace exactly one retired actor without recreating the match driver.
// Array indices are policy identities: Counts stays slot 0 across waves.
public final function bool RebindOwnedSlot(int Slot, SFXPawn Replacement)
{
    local SFXPawn Previous;
    local SFXPawn CurrentHost;
    local SFXAI_Core Bot;
    local MoveObservation EmptyObservation;
    local int I;
    if (int(Role) != 3 || Slot < 0 || Slot >= 3 || Squad.Length != 3 ||
        HostController == None || HostController.bDeleteMe ||
        HostController.WorldInfo != WorldInfo || !HostController.IsLocalPlayerController() ||
        WorldInfo.GetALocalPlayerController() != HostController ||
        Replacement == None || Replacement.bDeleteMe || Replacement.WorldInfo != WorldInfo ||
        Replacement.bIsDead || Replacement.bIsDowned || Replacement.Health <= 0 ||
        Replacement.GetTeamNum() != HostTeam ||
        Rescue == None || Rescue.bDeleteMe || Rescue.Members.Length != 3 || !Rescue.ActiveMatch())
    {
        return false;
    }
    CurrentHost = SFXPawn(HostController.Pawn);
    Bot = SFXAI_Core(Replacement.Controller);
    if (CurrentHost == None || CurrentHost == Replacement || CurrentHost.bDeleteMe ||
        CurrentHost.WorldInfo != WorldInfo || CurrentHost.Controller != HostController ||
        !CurrentHost.IsA('SFXPawn_PlayerMP') || CurrentHost.GetTeamNum() != HostTeam ||
        CurrentHost.Squad == None || Replacement.Squad != CurrentHost.Squad ||
        Bot == None || Bot.bDeleteMe || Bot.bDying || Bot.WorldInfo != WorldInfo ||
        Bot.Pawn != Replacement || Bot.MyBP != Replacement)
    {
        return false;
    }
    Previous = Squad[Slot];
    if (Previous == Replacement) { return true; }
    if (Previous != None && !Previous.bDeleteMe && !Previous.bIsDead) { return false; }
    if (Rescue.Members[Slot] != Previous ||
        (Objectives != None && (Objectives.bDeleteMe || Objectives.Roster.Length != 3 ||
         Objectives.Roster[Slot] != Previous)))
    {
        return false;
    }
    for (I = 0; I < 3; I++)
    {
        if (I != Slot && Squad[I] == Replacement) { return false; }
    }
    // Preserve the world's teacher-contamination latch and mark before any
    // model can issue orders to the new pawn.
    if ((bOrdersEnabled || bModelOrdersEverEnabled) &&
        !class'SGNativeTeacherGuard'.static.Mark(Replacement))
    {
        return false;
    }
    for (I = 0; I < 3; I++)
    {
        if (I == Slot || (Previous != None && Rescue.Slots[I].Target == Previous))
        {
            Rescue.Finish(I, "owned squad slot replaced at wave boundary");
        }
    }
    if (Objectives != None && Objectives.Worker != None &&
        (Objectives.Worker.bDeleteMe ||
         Objectives.Roster.Find(SFXPawn(Objectives.Worker.MyBP)) == Slot))
    {
        Objectives.CancelAll();
    }
    Rescue.Members[Slot] = Replacement;
    Rescue.Host = CurrentHost;
    if (Objectives != None) { Objectives.Roster[Slot] = Replacement; }
    Squad[Slot] = Replacement;
    HostPawn = CurrentHost;
    Observations[Slot] = EmptyObservation;
    NextDecisionTime[Slot] = 0;
    if (OffPawn == Previous) { OffPawn = None; OffController = None; }
    return true;
}

public final function bool SetOrdersEnabled(bool bEnable)
{
    local SFXPawn Member;
    local int I;
    if (int(Role) != 3 || HostController == None || HostController.bDeleteMe)
    {
        return false;
    }
    if (bEnable == bOrdersEnabled)
    {
        return true;
    }
    if (bEnable)
    {
        // A replacement driver cannot make a previously instructed pawn a
        // native-only teacher. Register each pawn before issuing any orders.
        foreach Squad(Member)
        {
            if (Member != None && !Member.bDeleteMe && !class'SGNativeTeacherGuard'.static.Mark(Member))
            {
                return false;
            }
        }
        ClearTimer('ObserveOffMode');
        OffPawn = None;
        bOrdersEnabled = true;
        bModelOrdersEverEnabled = true;
        SetTimer(1.0, true, 'DecideForSquad');
    }
    else
    {
        for (I = 0; I < 3; I++) Observations[I].OnlineId = 0;
        bOrdersEnabled = false;
        ClearTimer('DecideForSquad');
        if (Rescue != None) { Rescue.CancelAll(); }
        if (Objectives != None) { Objectives.CancelAll(); }
        OffPawn = None;
        SetTimer(3.0, true, 'ObserveOffMode');
    }
    return true;
}

public final function DecideForSquad()
{
    local int Index;
    local SFXAI_Core Bot;
    local int Action;
    local float Confidence;
    local Actor Target;
    local string AnchorRole;
    local string DecisionSource;
    local string Inputs;
    local SFXPawn CurrentPawn;
    local GameAICommand Before;
    local GameAICommand After;
    if (HostController == None || HostController.bDeleteMe || HostController.WorldInfo != WorldInfo ||
        !HostController.IsLocalPlayerController() || WorldInfo.GetALocalPlayerController() != HostController)
    {
        ClearTimer('DecideForSquad');
        Destroy();
        return;
    }
    if (!bOrdersEnabled)
    {
        return;
    }
    // The spectator camera can target any living actor. Only the real local
    // player's possessed pawn can become their replacement after respawn.
    CurrentPawn = SFXPawn(HostController.Pawn);
    HostPawn = None;
    if (CurrentPawn != None && !CurrentPawn.bDeleteMe && CurrentPawn.WorldInfo == WorldInfo &&
        CurrentPawn.Controller == HostController && CurrentPawn.IsA('SFXPawn_PlayerMP') &&
        CurrentPawn.GetTeamNum() == HostTeam)
    {
        HostPawn = CurrentPawn;
    }
    for (Index = 0; Index < Squad.Length; Index++)
    {
        // One dead, disconnected or despawned teammate cannot prevent surviving
        // squad members from treating eligible players.
        if (Squad[Index] == None || Squad[Index].bDeleteMe) { continue; }
        Bot = SFXAI_Core(Squad[Index].Controller);
        if (Bot == None || Bot.MyBP != Squad[Index]) { continue; }
        if (Observations[Index].Count > 0)
        {
            Observations[Index].SampleTime = WorldInfo.GameTimeSeconds;
            Observations[Index].Displacement = VSize(Squad[Index].Location - Observations[Index].InitialBot);
            Observations[Index].FixedAnchorProgress = VSize(Observations[Index].InitialAnchor - Observations[Index].InitialBot) -
                VSize(Observations[Index].InitialAnchor - Squad[Index].Location);
            SampleEvidence(Index, Bot);
        }
        Before = Bot.GetActiveCommand();
        if (class'SGIndependentSquadMovement'.static.Update(Bot, HostPawn, HostController, HostTeam, Squad, Rescue, Objectives, DistanceScaleUU,
                                                          ArrivalRadiusUU, NextDecisionTime[Index], Action, Confidence, Target, AnchorRole, DecisionSource, Inputs, Index))
        {
            After = Bot.GetActiveCommand();
            Observations[Index].Count++;
            Observations[Index].Source = DecisionSource;
            if (DecisionSource == "transformer" || DecisionSource == "agi_counts") { Observations[Index].ModelCount++; }
            else { Observations[Index].RuleCount++; }
            Observations[Index].IssuedTime = WorldInfo.GameTimeSeconds;
            Observations[Index].Action = Action;
            Observations[Index].Confidence = Confidence;
            Observations[Index].InitialBot = Squad[Index].Location;
            Observations[Index].InitialAnchor = Target.Location;
            Observations[Index].TargetName = Target.Name;
            Observations[Index].Target = Target;
            Observations[Index].TargetPath = PathName(Target);
            // A true MoveToGoal return can coexist with a rejected PushCommand.
            // Only a newly active, matching command belongs to this dispatch.
            Observations[Index].PreviousCommandPath = PathName(Before);
            Observations[Index].Command = None;
            if (After != None && After != Before && After.IsA('SFXAICmd_MoveToGoal') &&
                Target != None && Bot.MoveGoal == Target)
            {
                if (Action == 1 || Action == 4 || DecisionSource == "objective_route_rule" ||
                    (Action == 3 && Objectives != None && Objectives.OwnedCommand(Bot) == After) ||
                    (Action == 2 && Rescue.Slots[Index].MoveCommand == After &&
                     Rescue.Slots[Index].Bot == Bot && Rescue.Slots[Index].Target == Target))
                {
                    Observations[Index].Command = After;
                }
            }
            Observations[Index].CommandPath = PathName(Observations[Index].Command);
            Stamp(Observations[Index]);
            Observations[Index].OnlineId = 0;
            if (DecisionSource == "transformer" && Rescue.ModelBank != None)
            {
                Observations[Index].OnlineActor = Squad[Index];
                Observations[Index].OnlineAI = Bot;
                Observations[Index].Inputs = Inputs;
                Observations[Index].OnlineId = Rescue.ModelBank.NextOnlineDecision();
                if (Action == 3 && Objectives != None && Objectives.Worker == Bot)
                {
                    Objectives.OnlineId = Observations[Index].OnlineId;
                    Objectives.OnlineInputs = Inputs;
                }
            }
            Observations[Index].NativeRecoveriesAtIssue = Rescue.Slots[Index].ReturnedToStanding;
            Observations[Index].bSampleRecorded = false;
            Observations[Index].bRecoveryRecorded = false;
            Observations[Index].AnchorRole = AnchorRole;
            Observations[Index].SampleTime = -1;
            Observations[Index].Displacement = 0;
            Observations[Index].FixedAnchorProgress = 0;
            if (Action == 2)
            {
                EmitEvidence(Index, Bot, Observations[Index], "rescue_request_accepted", DecisionSource, false);
            }
            else if (Action == 3)
            {
                if (DecisionSource == "objective_route_rule")
                {
                    EmitEvidence(Index, Bot, Observations[Index], "objective_route_submitted", DecisionSource, false);
                }
                else
                {
                    EmitEvidence(Index, Bot, Observations[Index], "objective_request_accepted", DecisionSource, false);
                }
            }
            else if (Observations[Index].Command != None)
            {
                EmitEvidence(Index, Bot, Observations[Index], "order_accepted", DecisionSource, false);
            }
            else
            {
                EmitEvidence(Index, Bot, Observations[Index], "order_submitted_unconfirmed", DecisionSource, false);
            }
        }
    }
}

function Stamp(out MoveObservation O)
{
    local SFXGRI GRI;
    O.Generation = 0;
    O.Digest = "1fa8295b3458648c9c094302f8b18890d642588d14f881a2924b87cc4c3ed448";
    O.Wire = "baked";
    if (Rescue.ModelBank != None)
    {
        O.Generation = Rescue.ModelBank.ActiveGeneration;
        if (Rescue.ModelBank.Active != None)
        {
            O.Digest = Rescue.ModelBank.Active.AllyDigest;
            O.Wire = Rescue.ModelBank.Active.AllyWireAdler;
        }
    }
    if (O.Source == "agi_counts")
    {
        O.Generation = 0;
        O.Digest = class'SGME3CountsPolicy'.static.PolicyDigest();
        O.Wire = "baked";
    }
    else if (O.Source != "transformer")
    {
        // A reference/navigation rule did not issue a neural-model action.
        O.Generation = 0;
        O.Digest = "none";
        O.Wire = "rule";
    }
    GRI = SFXGRI(WorldInfo.GRI);
    O.WaveAtIssue = -1;
    if (GRI != None && GRI.WaveCoordinator != None) O.WaveAtIssue = GRI.WaveCoordinator.GetFriendlyCurrentWaveNumber();
}

function EmitEvidence(int Slot, SFXAI_Core AI, out MoveObservation O, string EventName, string Origin, bool bSameCommand)
{
    local SGHotBank Bank;
    local SFXGRI GRI;
    local string D;
    if (Rescue == None || !Rescue.ActiveMatch() || WorldInfo.Game == None || AI == None ||
        bEvidenceOpenFailed) { return; }
    Bank = Rescue.ModelBank;
    GRI = SFXGRI(WorldInfo.GRI);
    if (Bank == None || Bank.EvidenceRows >= 200 || GRI == None || GRI.WaveCoordinator == None) { return; }
    D = Chr(9);
    if (EvidenceWriter == None)
    {
        EvidenceWriter = Spawn(class'FileWriter', Self);
        if (EvidenceWriter == None || !EvidenceWriter.OpenFile("SGAllyActions", 0, "tsv", true, false))
        {
            bEvidenceOpenFailed = true;
            if (EvidenceWriter != None) { EvidenceWriter.Destroy(); EvidenceWriter = None; }
            return;
        }
        EvidenceWriter.Logf("schema" $ D $ "map" $ D $ "world" $ D $ "state" $ D $ "side" $ D $ "source" $
            D $ "event" $ D $ "enabled" $ D $ "generation_at_issue" $ D $ "sha256" $ D $ "wire_adler32" $
            D $ "generation_observed" $ D $ "start_t" $ D $ "seen_t" $ D $ "actor" $ D $ "controller" $
            D $ "target" $ D $ "command_before" $ D $ "command_at_start" $ D $ "command_seen" $ D $ "same_command" $ D $ "sequence" $ D $ "action" $ D $ "confidence" $
            D $ "start_location" $ D $ "seen_location" $ D $ "initial_target_location" $ D $ "moved" $
            D $ "progress_to_initial_target" $ D $ "verified_recoveries" $ D $ "wave_start" $ D $ "wave_seen");
    }
    if (!Bank.ReserveEvidenceRow()) { return; }
    EvidenceWriter.Logf("sg-action-v1" $ D $ WorldInfo.GetMapName(true) $ D $ PathName(WorldInfo) $
        D $ WorldInfo.Game.GetStateName() $ D $ "ally" $ D $ Origin $ D $ EventName $
        D $ bOrdersEnabled $ D $ O.Generation $ D $ O.Digest $ D $ O.Wire $ D $ Bank.ActiveGeneration $
        D $ O.IssuedTime $ D $ WorldInfo.GameTimeSeconds $ D $ PathName(Squad[Slot]) $ D $ PathName(AI) $
        D $ O.TargetPath $ D $ O.PreviousCommandPath $ D $ O.CommandPath $ D $ PathName(AI.GetActiveCommand()) $ D $ bSameCommand $ D $ O.Count $ D $ O.Action $ D $ O.Confidence $
        D $ O.InitialBot $ D $ Squad[Slot].Location $ D $ O.InitialAnchor $ D $ O.Displacement $
        D $ O.FixedAnchorProgress $ D $ Rescue.Slots[Slot].ReturnedToStanding $
        D $ O.WaveAtIssue $ D $ GRI.WaveCoordinator.GetFriendlyCurrentWaveNumber());
}

function FinishOnline(int Slot, SFXAI_Core AI, string Result)
{
    local MoveObservation O;
    local string PolicyId;
    O = Observations[Slot];
    if (O.OnlineId <= 0 || O.Source != "transformer" || O.OnlineActor != Squad[Slot] ||
        O.OnlineAI != AI || Rescue == None || Rescue.ModelBank == None || !Rescue.ActiveMatch() ||
        AI.MyBP != Squad[Slot] || AI.Pawn != Squad[Slot] || Squad[Slot].bIsDead ||
        Squad[Slot].bIsDowned || Squad[Slot].Health <= 0) return;
    PolicyId = O.Digest;
    if (O.Wire == "baked") PolicyId = "compiled-default";
    Rescue.ModelBank.RecordOnline(O.OnlineId, Squad[Slot], "ally", O.Inputs, O.Action, PolicyId, Result);
    Observations[Slot].OnlineId = 0;
}

function SampleEvidence(int Slot, SFXAI_Core AI)
{
    local MoveObservation O;
    local bool bMatching;
    local SFXPawn_PlayerParty Target;
    O = Observations[Slot];
    if (O.Count == 0 || Rescue == None) { return; }
    bMatching = O.Command != None && AI.GetActiveCommand() == O.Command &&
        O.Command.IsA('SFXAICmd_MoveToGoal') && O.Target != None && AI.MoveGoal == O.Target;
    if (!O.bSampleRecorded)
    {
        if (bMatching && O.Displacement >= 20.0 && O.FixedAnchorProgress >= 12.0)
        {
            if (O.Action == 1 || O.Action == 4) FinishOnline(Slot, AI, "progress");
            EmitEvidence(Slot, AI, O, "confirmed_approach", O.Source, true);
            Observations[Slot].bSampleRecorded = true;
        }
        else if (WorldInfo.GameTimeSeconds >= O.IssuedTime + 4.0)
        {
            // Score a stall only while this specific order owns a living actor
            // and an unchanged, still-distant anchor. Interrupted orders abstain.
            if (bMatching && (O.Action == 1 || O.Action == 4) && Pawn(O.Target) != None &&
                Pawn(O.Target).Health > 0 && !O.Target.bDeleteMe &&
                VSize(O.Target.Location - O.InitialAnchor) < 12.0 &&
                VSize(O.Target.Location - Squad[Slot].Location) > ArrivalRadiusUU + 24.0 &&
                O.Displacement < 12.0) FinishOnline(Slot, AI, "failed");
            EmitEvidence(Slot, AI, O, "position_sample", O.Source, bMatching);
            Observations[Slot].bSampleRecorded = true;
        }
    }
    if (O.Action == 2 && !O.bRecoveryRecorded && Rescue.Slots[Slot].ReturnedToStanding > O.NativeRecoveriesAtIssue)
    {
        Target = SFXPawn_PlayerParty(O.Target);
        if (Target != None && !Target.bDeleteMe && !Target.bIsDead && !Target.bIsDowned && Target.Health > 0)
        {
            FinishOnline(Slot, AI, "progress");
            EmitEvidence(Slot, AI, O, "verified_native_recovery", O.Source, bMatching);
        }
        Observations[Slot].bRecoveryRecorded = true;
    }
}

public final function ObserveOffMode()
{
    local int I;
    local SFXPawn Member;
    local SFXAI_Core AI;
    local SFXGRI GRI;
    if (bOrdersEnabled || Rescue == None || Rescue.ModelBank == None ||
        Rescue.ModelBank.EvidenceRows >= 200 || bEvidenceOpenFailed) { ClearTimer('ObserveOffMode'); return; }
    GRI = SFXGRI(WorldInfo.GRI);
    if (!Rescue.ActiveMatch() || !class'SGNativeTeacherGuard'.static.HordeOnly(GRI))
    {
        OffPawn = None;
        return;
    }
    if (LastOffRow > 0 && WorldInfo.GameTimeSeconds < LastOffRow + 60.0) { return; }
    for (I = 0; I < Squad.Length; I++)
    {
        Member = Squad[I];
        if (Member == None || Member.bDeleteMe || Member.bIsDead || Member.bIsDowned || Member.Health <= 0) { continue; }
        AI = SFXAI_Core(Member.Controller);
        if (AI == None || AI.MyBP != Member) { continue; }
        if (OffPawn == Member && OffController == AI && WorldInfo.GameTimeSeconds > OffStart.IssuedTime)
        {
            OffStart.Displacement = VSize(Member.Location - OffStart.InitialBot);
            EmitEvidence(I, AI, OffStart, "off_wave_observation", "model_off_observation",
                         OffStart.Command != None && OffStart.Command == AI.GetActiveCommand());
            LastOffRow = WorldInfo.GameTimeSeconds;
            OffPawn = None;
        }
        else
        {
            OffPawn = Member;
            OffController = AI;
            OffStart.IssuedTime = WorldInfo.GameTimeSeconds;
            OffStart.InitialBot = Member.Location;
            OffStart.Action = -1;
            OffStart.Displacement = 0;
            OffStart.Command = AI.GetActiveCommand();
            OffStart.CommandPath = PathName(OffStart.Command);
            OffStart.TargetPath = "none";
            Stamp(OffStart);
        }
        return;
    }
    OffPawn = None;
}

public final function bool IsNativeTeacherEligible(SFXPawn Member)
{
    return HostController != None && !HostController.bDeleteMe && HostController.WorldInfo == WorldInfo &&
        Member != None && !Member.bDeleteMe && Member.WorldInfo == WorldInfo && Member.GetTeamNum() == HostTeam &&
        SFXAI_Core(Member.Controller) != None && SFXAI_Core(Member.Controller).MyBP == Member &&
        Squad.Find(Member) >= 0 && !bOrdersEnabled && !bModelOrdersEverEnabled &&
        class'SGNativeTeacherGuard'.static.Clean(Member);
}

public event function Destroyed()
{
    ClearTimer('DecideForSquad');
    ClearTimer('ObserveOffMode');
    if (Rescue != None && !Rescue.bDeleteMe) { Rescue.CancelAll(); Rescue.Destroy(); }
    if (Objectives != None && !Objectives.bDeleteMe) { Objectives.CancelAll(); Objectives.Destroy(); }
    if (EvidenceWriter != None) { EvidenceWriter.CloseFile(); EvidenceWriter.Destroy(); EvidenceWriter = None; }
    Super.Destroyed();
}

public final function string DescribeSlot(int Slot)
{
    local MoveObservation O;
    local string Mode;
    if (Slot < 0 || Slot >= Squad.Length || Squad[Slot] == None)
    {
        return "No enrolled pawn at slot " $ Slot;
    }
    O = Observations[Slot];
    if (class'SGME3CountsPolicy'.static.ForSlot(Slot)) { Mode = " policy=agi_counts"; }
    else { Mode = " policy=transformer"; }
    Mode $= " enabled=" $ bOrdersEnabled $ " everEnabled=" $ bModelOrdersEverEnabled $
        " nativeTeacherEligible=" $ IsNativeTeacherEligible(Squad[Slot]);
    if (Rescue != None) { Mode $= " " $ Rescue.Describe(Squad[Slot]); }
    if (O.Count == 0)
    {
        return Squad[Slot].Name $ Mode $ " model orders=0";
    }
    return Squad[Slot].Name $ Mode $ " model orders=" $ O.ModelCount $ " navigation rules=" $ O.RuleCount $ " source=" $ O.Source $ " action=" $ O.Action $
        " target=" $ O.TargetName $ " anchorRole=" $ O.AnchorRole $ " confidence=" $ O.Confidence $ " issued=" $ O.IssuedTime $ " sampled=" $ O.SampleTime $
        " displacement=" $ O.Displacement $ " towardsInitialAnchor=" $ O.FixedAnchorProgress;
}

defaultproperties
{
    RemoteRole=ENetRole.ROLE_None
    bHidden=true
    bCollideActors=false
    bBlockActors=false
}
