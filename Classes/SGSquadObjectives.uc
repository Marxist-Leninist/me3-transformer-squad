class SGSquadObjectives extends Actor;

// One model-directed participant at a time. The original wave, its objective
// actors, and the stock AI controller own all scoring and interaction state.
var PlayerController LocalHost;
var byte HostTeam;
var array<SFXPawn> Roster;
var SFXAI_Core Worker;
var SFXWave_Operation ActiveOperation;
var Actor Goal;
var name TaskKind;
var GameAICommand LeasedMove;
var bool bOwnFocus;
var bool bSentUse;
var bool bFocusObserved;
var int OnlineId;
var string OnlineInputs;
var bool bWasOutsideUpload;
var bool bMembershipObserved;
var float Deadline;
var float NextRequest;
var float Started;
var float EarliestUseTime;
var int InitialCount;
var string TargetPath;
var string WorkerPath;
var string ControllerPath;
var string OperationPath;
var string ModelSource;
var string ModelDigest;
var string ModelAdler;
var int ModelGeneration;
var SGHotBank ModelBank;
var FileWriter Receipts;
var bool bTriedWriter;
var int Rows;
var string CaptureId;
var class<SGObjectiveReceiptReader> CreditReader;
var SFXWave LookupWave;
var class<SGEscortReader> EscortReader;
var SFXWave EscortLookupWave;
var float EscortStopUU;
var float NextEscortMove;
var bool bEscortSawOutside;
var Actor CarriedAtRequest;
var string ItemPath;

public final function bool Initialize(PlayerController HostPC, array<SFXPawn> Members)
{
    local int I;
    if (LocalHost != None || HostPC == None || HostPC.Pawn == None || Members.Length != 3 ||
        WorldInfo == None || WorldInfo.GetALocalPlayerController() != HostPC ||
        !HostPC.IsLocalPlayerController() || int(Role) != 3) { return false; }
    for (I = 0; I < Members.Length; I++)
    {
        if (Members[I] == None || Members.Find(Members[I]) != I || Members[I] == HostPC.Pawn ||
            Members[I].WorldInfo != WorldInfo || SFXAI_Core(Members[I].Controller) == None ||
            Members[I].GetTeamNum() != HostPC.Pawn.GetTeamNum()) { return false; }
    }
    LocalHost = HostPC;
    HostTeam = HostPC.Pawn.GetTeamNum();
    Roster = Members;
    ModelBank = class'SGHotBankAccess'.static.FindOrCreate(Self);
    return true;
}

function bool PrivateMatch()
{
    local SFXGRI GRI;
    local SFXTelemetryGameSession Session;
    if (LocalHost == None || LocalHost.bDeleteMe || WorldInfo == None || WorldInfo.bIsLobbyLevel ||
        WorldInfo.GetALocalPlayerController() != LocalHost || LocalHost.WorldInfo != WorldInfo ||
        !LocalHost.IsLocalPlayerController() || int(Role) != 3) { return false; }
    GRI = SFXGRI(WorldInfo.GRI);
    Session = class'SFXTelemetry'.static.GetInstanceGameSession();
    return Session != None && Session.bPrivateGame && GRI != None && GRI.bMultiplayer &&
        !GRI.IsGameOver() && GRI.WaveCoordinator != None && !GRI.WaveCoordinator.WavesAreLoading;
}

function SFXWave_Operation Operation()
{
    local SFXWave W;
    local SFXWave_Operation Result;
    if (!PrivateMatch()) { return None; }
    foreach SFXGRI(WorldInfo.GRI).WaveCoordinator.ActiveWaves(W)
    {
        if (W == None || W.IsLoading) { return None; }
        if (W.IsActive && SFXWave_Operation(W) != None)
        {
            if (Result != None || !SFXWave_Operation(W).SuccessfullySpawnedObjectives) { return None; }
            Result = SFXWave_Operation(W);
        }
    }
    return Result;
}

function bool MemberReady(SFXAI_Core Bot)
{
    local SFXPawn P;
    if (Bot == None || Bot.bDeleteMe || Bot.bDying || Bot.WorldInfo != WorldInfo) { return false; }
    P = SFXPawn(Bot.MyBP);
    return P != None && Roster.Find(P) >= 0 && !P.bDeleteMe && !P.bIsDead && !P.bIsDowned &&
        P.Health > 0 && P.Controller == Bot && Bot.Pawn == P && P.WorldInfo == WorldInfo &&
        P.GetTeamNum() == HostTeam && Bot.ObjectiveGoalActor == None;
}

function bool ActualObjective(SFXWave_Operation Op, Actor Candidate)
{
    local SFXOperationObjective O;
    O = SFXOperationObjective(Candidate);
    return O != None && !O.bDeleteMe && O.WorldInfo == WorldInfo && O.OwnerWave == Op &&
        Op.ObjectiveActors.Find(O) >= 0;
}

public final function bool Deposited(SFXWave Wave, Actor ExactItem)
{
    local SFXEngagement_Retrieve R;
    R = SFXEngagement_Retrieve(Wave);
    return PrivateMatch() && R != None && R.WaveCoordinator == SFXGRI(WorldInfo.GRI).WaveCoordinator &&
        ExactItem != None && R.DroppedOffPickups.Find(SFXOperationObjective(ExactItem)) >= 0;
}

public final function bool InUploadZone(SFXWave Wave, SFXPawn Player)
{
    local SFXEngagement_Annex A;
    A = SFXEngagement_Annex(Wave);
    return PrivateMatch() && A != None && A.WaveCoordinator == SFXGRI(WorldInfo.GRI).WaveCoordinator &&
        SFXPawn_Player(Player) != None && A.PlayersInAnnexZone.Find(SFXPawn_Player(Player)) >= 0;
}

function bool HasObjectiveType(SFXWave_Operation Op, name RequiredType)
{
    local Actor A;
    if (Op == None) { return false; }
    foreach Op.ObjectiveActors(A)
    {
        if (ActualObjective(Op, A) && A.IsA(RequiredType)) { return true; }
    }
    return false;
}

function bool ReaderFor(SFXWave Wave)
{
    if (!PrivateMatch() || Wave == None || Wave.WaveCoordinator != SFXGRI(WorldInfo.GRI).WaveCoordinator ||
        (SFXEngagement_Retrieve(Wave) == None && SFXEngagement_Disarm(Wave) == None)) { return false; }
    if (CreditReader != None) { return true; }
    if (LookupWave == Wave || !Wave.IsActive || Wave.IsLoading || Operation() != Wave ||
        (SFXEngagement_Retrieve(Wave) != None && !HasObjectiveType(SFXWave_Operation(Wave), 'SFXObjective_Retrieve_PickupObject')) ||
        (SFXEngagement_Disarm(Wave) != None && !HasObjectiveType(SFXWave_Operation(Wave), 'SFXObjective_Disarm_Base')))
    { return false; }
    LookupWave = Wave;
    CreditReader = class<SGObjectiveReceiptReader>(class'SFXEngine'.static.LoadSeekFreeObjectBlocking(
        "SGObjectiveCredit.SGObjectiveReceiptImpl", class'Class'));
    return CreditReader != None;
}

public final function Actor CarriedItem(SFXWave Wave, SFXPawn Player)
{
    local SFXEngagement_Retrieve R;
    local Actor Item;
    local Actor MatchingItem;
    R = SFXEngagement_Retrieve(Wave);
    if (R == None || SFXPawn_Player(Player) == None || !R.IsCarryingPickup(SFXPawn_Player(Player)) ||
        !ReaderFor(Wave)) { return None; }
    foreach R.ObjectiveActors(Item)
    {
        if (!ActualObjective(R, Item) || !Item.IsA('SFXObjective_Retrieve_PickupObject') ||
            Deposited(R, Item) || !CreditReader.static.Carries(Item, SFXPawn_Player(Player))) { continue; }
        if (MatchingItem != None) { return None; }
        MatchingItem = Item;
    }
    return MatchingItem;
}

public final function bool DeliveredBy(SFXWave Wave, Actor Item, SFXPawn Player)
{
    local SFXEngagement_Retrieve R;
    R = SFXEngagement_Retrieve(Wave);
    return R != None && Player != None && ActualObjective(R, Item) && Deposited(R, Item) &&
        !R.IsCarryingPickup(SFXPawn_Player(Player)) && ReaderFor(Wave) &&
        CreditReader.static.Delivered(Item, SFXPawn_Player(Player));
}

public final function bool DisabledBy(SFXWave Wave, Actor Device, SFXPawn Player)
{
    local SFXEngagement_Disarm D;
    D = SFXEngagement_Disarm(Wave);
    return D != None && Player != None && ActualObjective(D, Device) &&
        D.DisabledBombs.Find(SFXOperationObjective(Device)) >= 0 && ReaderFor(Wave) &&
        CreditReader.static.Disabled(Device, SFXPawn_Player(Player));
}

function bool ReadEscort(SFXWave Wave, SFXPawn Player, out SFXPawn Drone, out float Radius,
                         out bool Listed, out bool Inside, out bool Arrived)
{
    local Actor Destination;
    local float Progress;
    local SFXWave_Operation Op;
    Op = SFXWave_Operation(Wave);
    if (Op == None || SFXPawn_Player(Player) == None || !PrivateMatch() ||
        !Op.IsA('SFXEngagement_MobileAnnex_Base') || Op.WaveCoordinator != SFXGRI(WorldInfo.GRI).WaveCoordinator)
    { return false; }
    if (EscortReader == None)
    {
        if (EscortLookupWave == Wave || !Wave.IsActive || Wave.IsLoading || Operation() != Wave ||
            !HasObjectiveType(Op, 'SFXObjective_MobileAnnex')) { return false; }
        EscortLookupWave = Wave;
        EscortReader = class<SGEscortReader>(class'SFXEngine'.static.LoadSeekFreeObjectBlocking(
            "SGEscortObjective.SGEscortSnapshot", class'Class'));
    }
    return EscortReader != None && EscortReader.static.Read(Op, SFXPawn_Player(Player), Drone,
        Destination, Radius, Progress, Listed, Inside, Arrived);
}

public final function bool EscortMembership(SFXWave Wave, SFXPawn Player, Actor Drone,
                                          out bool Listed, out bool InRange)
{
    local SFXPawn ActualDrone;
    local bool Arrived;
    local float Radius;
    Listed = false; InRange = false;
    if (Drone == None || !ReadEscort(Wave, Player, ActualDrone, Radius, Listed, InRange, Arrived) ||
        ActualDrone != Drone) { Listed = false; InRange = false; return false; }
    return true;
}

function Actor RetrieveGoal(SFXEngagement_Retrieve R, SFXPawn P, bool Carrying)
{
    local Actor Candidate;
    local Actor Nearest;
    local float Distance;
    local float Best;
    foreach R.ObjectiveActors(Candidate)
    {
        if (!ActualObjective(R, Candidate)) { continue; }
        if (Carrying)
        {
            if (!Candidate.IsA('SFXObjective_Retrieve_DropoffLocation')) { continue; }
        }
        else if (!Candidate.IsA('SFXObjective_Retrieve_PickupObject') ||
                 !SFXOperationObjective(Candidate).bActivated || Deposited(R, Candidate)) { continue; }
        Distance = VSizeSq(Candidate.Location - P.Location);
        if (Nearest == None || Distance < Best) { Nearest = Candidate; Best = Distance; }
    }
    return Nearest;
}

function Actor AnnexGoal(SFXEngagement_Annex Annex)
{
    local Actor Marker;
    local int I;
    foreach Annex.ObjectiveActors(Marker)
    {
        if (!ActualObjective(Annex, Marker) || !SFXOperationObjective(Marker).bActivated) { continue; }
        for (I = 0; I < Annex.ObjectiveSpawnPointData.Length; I++)
        {
            if (Annex.ObjectiveSpawnPointData[I].ObjectiveActor == Marker &&
                Annex.ObjectiveSpawnPointData[I].AnnexZoneLocation != None &&
                !Annex.ObjectiveSpawnPointData[I].AnnexZoneLocation.bDeleteMe &&
                Annex.ObjectiveSpawnPointData[I].AnnexZoneLocation.WorldInfo == WorldInfo)
            {
                return Annex.ObjectiveSpawnPointData[I].AnnexZoneLocation;
            }
        }
        return Marker;
    }
    return None;
}

public final function bool Observe(SFXPawn Player, out Actor Target, out name Kind,
                                  out SFXWave Wave, out int Count, out bool bCarrying)
{
    local SFXWave_Operation Op;
    local SFXObjective_AssassinationBase Mark;
    local SFXEngagement_Retrieve Retrieve;
    local SFXEngagement_Disarm Disarm;
    local SFXEngagement_Annex Annex;
    local SFXPawn Drone;
    local float Radius;
    local bool Listed;
    local bool Inside;
    local bool Arrived;
    Target = None; Kind = 'None'; Count = 0; bCarrying = false;
    Op = Operation(); Wave = Op;
    if (Op == None || SFXPawn_Player(Player) == None || Player.bDeleteMe ||
        Player.WorldInfo != WorldInfo || Player.GetTeamNum() != HostTeam || Player.Controller == None ||
        (!Player.Controller.IsA('SFXPlayerControllerMP') && Roster.Find(Player) < 0)) { return false; }
    if (SFXEngagement_Assassination(Op) != None)
    {
        Mark = SFXEngagement_Assassination(Op).GetAssassinationObjective();
        if (!ActualObjective(Op, Mark)) { return false; }
        Count = Mark.NumTargetsKilled; Kind = 'Assassination'; Target = Mark.CurrentTarget;
    }
    else if (SFXEngagement_Retrieve(Op) != None)
    {
        Retrieve = SFXEngagement_Retrieve(Op);
        Count = Retrieve.DroppedOffPickups.Length;
        bCarrying = Retrieve.IsCarryingPickup(SFXPawn_Player(Player));
        if (bCarrying) { Kind = 'Dropoff'; } else { Kind = 'Pickup'; }
        Target = RetrieveGoal(Retrieve, Player, bCarrying);
    }
    else if (SFXEngagement_Disarm(Op) != None)
    {
        Disarm = SFXEngagement_Disarm(Op); Kind = 'Disable'; Count = Disarm.NumDisarmsCompleted;
        if (ActualObjective(Op, Disarm.ActiveBomb) && Disarm.ActiveBomb.bActivated &&
            Disarm.DisabledBombs.Find(Disarm.ActiveBomb) < 0) { Target = Disarm.ActiveBomb; }
    }
    else if (SFXEngagement_Annex(Op) != None)
    {
        Annex = SFXEngagement_Annex(Op); Kind = 'Upload';
        Count = Annex.PlayersInAnnexZone.Length; Target = AnnexGoal(Annex);
    }
    else if (Op.IsA('SFXEngagement_MobileAnnex_Base') && ReadEscort(Op, Player, Drone, Radius, Listed, Inside, Arrived))
    {
        Target = Drone; Kind = 'Escort';
        if (Arrived) { Count = 1; }
    }
    return Target != None && !Target.bDeleteMe && Target.WorldInfo == WorldInfo;
}

public final function bool Snapshot(SFXAI_Core Bot, out Actor Target, out float DistanceUU, out name Kind)
{
    local SFXWave Wave;
    local int Count;
    local bool Carrying;
    if (!MemberReady(Bot) || !Observe(SFXPawn(Bot.MyBP), Target, Kind, Wave, Count, Carrying))
    { return false; }
    DistanceUU = VSize(Target.Location - Bot.MyBP.Location);
    return true;
}

public final function bool HasTask(SFXAI_Core Bot)
{
    return Bot != None && Worker == Bot;
}

public final function GameAICommand OwnedCommand(SFXAI_Core Bot)
{
    if (Bot != None && Worker == Bot) { return LeasedMove; }
    return None;
}

function bool HumanUsingArea(Actor Destination, float Range)
{
    local SFXPawn_Player Human;
    foreach WorldInfo.AllPawns(class'SFXPawn_Player', Human)
    {
        if (Human.Controller != None && Human.Controller.IsA('SFXPlayerControllerMP') &&
            !Human.bDeleteMe && Human.Health > 0 && !Human.bIsDowned && !Human.bIsDead &&
            VSizeSq(Human.Location - Destination.Location) <= (Range * Range)) { return true; }
    }
    return false;
}

function Record(name Event, int Count, string EvidenceOrigin)
{
    local string Tab;
    if (ModelSource == "transformer" && OnlineId > 0 && ModelBank != None && MemberReady(Worker) && PrivateMatch() &&
        (Event == 'marked_kill_credited' || Event == 'device_disabled_credited' ||
         Event == 'item_acquired_credited' || Event == 'item_delivered_credited' ||
         ((Event == 'escort_zone_entered' || (Event == 'native_zone_membership' && bWasOutsideUpload)) &&
          LeasedMove != None && LeasedMove == Worker.GetActiveCommand() && Worker.MoveGoal == Goal)))
    {
        ModelBank.RecordOnline(OnlineId, SFXPawn(Worker.MyBP), "ally", OnlineInputs, 3, ModelDigest, "progress");
        OnlineId = 0;
    }
    if (Rows >= 96 || ModelBank == None || ModelBank.bDeleteMe || WorldInfo == None) { return; }
    Tab = Chr(9);
    if (!bTriedWriter)
    {
        bTriedWriter = true;
        Receipts = Spawn(class'FileWriter', Self);
        if (Receipts != None && !Receipts.OpenFile("SGModelObjectiveActions", 0, "tsv", true, false))
        { Receipts.Destroy(); Receipts = None; }
        if (Receipts != None)
        {
            CaptureId = TimeStamp() $ ":" $ PathName(Self) $ ":" $ Receipts.Filename;
            Receipts.Logf("schema" $ Tab $ "capture" $ Tab $ "world" $ Tab $ "map" $ Tab $ "wave" $ Tab $
                "kind" $ Tab $ "pawn" $ Tab $ "controller" $ Tab $ "goal" $ Tab $ "origin" $ Tab $
                "event" $ Tab $ "startTime" $ Tab $ "sampleTime" $ Tab $ "initialCount" $ Tab $ "sampleCount" $
                Tab $ "generation" $ Tab $ "digest" $ Tab $ "wireAdler" $ Tab $ "item" $ Tab $ "policy_source");
        }
    }
    if (Receipts == None || !ModelBank.ReserveEvidenceRow()) { return; }
    Receipts.Logf("sg-model-objective-v3" $ Tab $ CaptureId $ Tab $ PathName(WorldInfo) $ Tab $ GetURLMap() $
        Tab $ OperationPath $ Tab $ TaskKind $ Tab $ WorkerPath $ Tab $ ControllerPath $ Tab $ TargetPath $
        Tab $ EvidenceOrigin $ Tab $ Event $ Tab $ Started $ Tab $ WorldInfo.GameTimeSeconds $
        Tab $ InitialCount $ Tab $ Count $ Tab $ ModelGeneration $ Tab $ ModelDigest $ Tab $ ModelAdler $ Tab $ ItemPath $ Tab $ ModelSource);
    Rows++;
}

function Release()
{
    if (Worker != None && !Worker.bDeleteMe)
    {
        if (LeasedMove != None && LeasedMove.Outer == Worker && Worker.MoveGoal == Goal &&
            (Worker.GetActiveCommand() == LeasedMove || Worker.FindCommandOfClass(class'SFXAICmd_MoveToGoal') == LeasedMove))
        { Worker.AbortCommand(LeasedMove, None); }
        if (bOwnFocus && Worker.GetForcedTarget() == Goal) { Worker.SetForcedTarget(None); }
    }
    OnlineId = 0; OnlineInputs = ""; ModelSource = ""; bWasOutsideUpload = false;
    Worker = None; ActiveOperation = None; Goal = None; LeasedMove = None; CarriedAtRequest = None;
    bOwnFocus = false; bSentUse = false; bFocusObserved = false; bMembershipObserved = false;
    bEscortSawOutside = false; EscortStopUU = 0; NextEscortMove = 0;
    NextRequest = WorldInfo.GameTimeSeconds + 3.0;
    ClearTimer('CheckTask');
}

public final function CancelAll()
{
    if (Worker != None) { Release(); }
}

function bool Approach(float StopUU)
{
    local GameAICommand Before;
    Before = Worker.GetActiveCommand();
    if (!class'SFXAICmd_MoveToGoal'.static.MoveToGoal(Worker, Goal, StopUU, true, true, false))
    { return false; }
    if (Worker.GetActiveCommand() == None || Worker.GetActiveCommand() == Before ||
        !Worker.GetActiveCommand().IsA('SFXAICmd_MoveToGoal') || Worker.MoveGoal != Goal)
    { return false; }
    LeasedMove = Worker.GetActiveCommand();
    return true;
}

function bool SendUse()
{
    local SFXSimpleUseModule UseModule;
    local BioCustomAction CA;
    local float Distance;
    if (bSentUse || Worker == None || Goal == None || !ActualObjective(ActiveOperation, Goal) ||
        (TaskKind != 'Pickup' && TaskKind != 'Disable') || !SFXOperationObjective(Goal).bActivated)
    { return false; }
    UseModule = Goal.GetModule(class'SFXSimpleUseModule');
    if (UseModule == None || !UseModule.m_bTargetable || !UseModule.IsDefaultActionPossible() ||
        UseModule.fUseRange <= 0 || !Worker.LineOfSightTo(Goal)) { return false; }
    Distance = VSize(Worker.MyBP.Location - Goal.Location);
    if (BioPlayerController(LocalHost) == None || Distance > BioPlayerController(LocalHost).InteractDistance ||
        Distance > UseModule.fUseRange || HumanUsingArea(Goal, FMax(240.0, UseModule.fUseRange + 64.0)) ||
        (Worker.MyBP.GetCurrentCustomAction(CA) && CA != None && CA.bDisableUse)) { return false; }
    // Both stock timed actions check moving/firing every half second. Stop only
    // this worker's verified approach and sample again after native movement settles.
    if (LeasedMove != None && LeasedMove.Outer == Worker && Worker.MoveGoal == Goal &&
        Worker.GetActiveCommand() == LeasedMove)
    {
        if (Worker.AbortCommand(LeasedMove, None))
        {
            LeasedMove = None;
            EarliestUseTime = WorldInfo.GameTimeSeconds + 0.25;
        }
        return false;
    }
    if (Worker.MyBP.IsFiring() || VSizeSq(Worker.MyBP.Velocity) > 9.0 ||
        WorldInfo.GameTimeSeconds < EarliestUseTime) { return false; }
    bSentUse = true;
    // Exact same actor-owned callback reached by stock ActivateUseModule.
    // The objective implementation may refuse a pawn whose class/controller is unsuitable.
    Record('use_requested', InitialCount, "model");
    UseModule.OnUsed(Worker.MyBP);
    return true;
}

// Older callers omit provenance and retain the Transformer bank identity.
// Counts supplies its immutable policy digest before any task/use receipt.
public final function bool Request(SFXAI_Core Bot, int ActionId, float Confidence, out Actor Target,
                                   optional string DecisionSource, optional string DecisionDigest)
{
    local SFXWave W;
    local Actor Destination;
    local Pawn Mark;
    local name Kind;
    local int Count;
    local bool Carrying;
    local bool Accepted;
    local float StopUU;
    local float EscortRadius;
    local SFXPawn Drone;
    local bool Listed;
    local bool Inside;
    local bool Arrived;
    if (DecisionSource != "" && DecisionSource != "transformer" && DecisionSource != "agi_counts") { return false; }
    if (DecisionSource == "agi_counts" && !class'SGHotBank'.static.DigestValid(DecisionDigest)) { return false; }
    if (Worker != None || ActionId != 3 || Confidence < 0 || Confidence > 1 ||
        WorldInfo.GameTimeSeconds < NextRequest || !MemberReady(Bot) ||
        !Observe(SFXPawn(Bot.MyBP), Destination, Kind, W, Count, Carrying)) { return false; }
    if ((Kind == 'Pickup' || Kind == 'Disable') && HumanUsingArea(Destination, 320.0)) { return false; }
    if (Kind == 'Assassination')
    {
        Mark = Pawn(Destination);
        if (Mark == None || Mark.Health <= 0 || Mark.Controller == None || !Bot.IsHostile(Mark.Controller) ||
            !Mark.IsValidTargetFor(Bot) || Mark.IsInvisible() || Bot.GetForcedTarget() != None ||
            Bot.FireTarget == Mark) { return false; }
    }
    if (Kind == 'Escort' && (!ReadEscort(W, SFXPawn(Bot.MyBP), Drone, EscortRadius, Listed, Inside, Arrived) ||
        Drone != Destination || Arrived || EscortRadius <= 0)) { return false; }
    Worker = Bot; ActiveOperation = SFXWave_Operation(W); Goal = Destination; TaskKind = Kind;
    if (Kind == 'Upload') bWasOutsideUpload = !InUploadZone(W, SFXPawn(Bot.MyBP));
    TargetPath = PathName(Goal); WorkerPath = PathName(Bot.MyBP); ControllerPath = PathName(Bot);
    ItemPath = "None"; CarriedAtRequest = None;
    if (Kind == 'Dropoff') { CarriedAtRequest = CarriedItem(W, SFXPawn(Bot.MyBP)); }
    if (CarriedAtRequest != None) { ItemPath = PathName(CarriedAtRequest); }
    if (Kind == 'Pickup') { ItemPath = TargetPath; }
    OperationPath = PathName(W); InitialCount = Count; Started = WorldInfo.GameTimeSeconds;
    ModelSource = "transformer";
    ModelGeneration = 0; ModelDigest = "compiled-default"; ModelAdler = "compiled-default";
    if (DecisionSource == "agi_counts")
    {
        ModelSource = "agi_counts";
        ModelDigest = DecisionDigest;
        ModelAdler = "baked";
    }
    else if (ModelBank != None && !ModelBank.bDeleteMe)
    {
        ModelGeneration = ModelBank.ActiveGeneration;
        if (ModelBank.Active != None)
        { ModelDigest = ModelBank.Active.AllyDigest; ModelAdler = ModelBank.Active.AllyWireAdler; }
    }
    Deadline = Started + 20.0;
    if (Kind == 'Assassination')
    {
        Bot.SetForcedTarget(Destination); bOwnFocus = Bot.GetForcedTarget() == Destination;
        if (bOwnFocus) { Bot.SelectTarget(); }
        Accepted = bOwnFocus;
    }
    else
    {
        StopUU = 40.0;
        if (Kind == 'Upload') { StopUU = 100.0; }
        if (Kind == 'Escort')
        {
            EscortStopUU = FMin(280.0, EscortRadius * 0.55); StopUU = EscortStopUU;
            bEscortSawOutside = Listed && !Inside;
            NextEscortMove = Started + 2.0;
        }
        if (VSize(Destination.Location - Bot.MyBP.Location) > StopUU) { Accepted = Approach(StopUU); }
        else if (Kind == 'Pickup' || Kind == 'Disable') { Accepted = SendUse(); }
        else if (Kind == 'Upload' && InUploadZone(W, SFXPawn(Bot.MyBP))) { Accepted = true; }
        else if (Kind == 'Escort' && Listed && Inside) { Accepted = true; }
    }
    if (!Accepted) { Release(); return false; }
    Target = Destination;
    Record('task_accepted', Count, "model");
    SetTimer(0.25, true, 'CheckTask');
    return true;
}

function CheckTask()
{
    local SFXWave W;
    local Actor Current;
    local name Kind;
    local int Count;
    local bool Carrying;
    local SFXPawn P;
    local BioPawn Mark;
    local SFXEngagement_Disarm Disarm;
    local SFXObjective_AssassinationBase Designation;
    local bool CurrentValid;
    local SFXPawn Drone;
    local float Radius;
    local bool Listed;
    local bool Inside;
    local bool Arrived;
    if (!MemberReady(Worker) || !PrivateMatch() || ActiveOperation == None) { Release(); return; }
    P = SFXPawn(Worker.MyBP);
    if (TaskKind == 'Assassination')
    {
        Mark = BioPawn(Goal);
        Designation = SFXEngagement_Assassination(ActiveOperation).GetAssassinationObjective();
        if (Designation != None && Mark != None && Mark.Health <= 0 &&
            Mark.KilledBy == Worker && SFXPawn(Mark) != None && SFXPawn(Mark).ReplicatedDeathInfo.KillerPawn == P &&
            Designation.NumTargetsKilled > InitialCount)
        { Record('marked_kill_credited', Designation.NumTargetsKilled, "model"); Release(); return; }
        if (Designation != None && Designation.NumTargetsKilled > InitialCount)
        { Record('marked_count_advanced', Designation.NumTargetsKilled, "world"); Release(); return; }
    }
    else if (TaskKind == 'Disable')
    {
        Disarm = SFXEngagement_Disarm(ActiveOperation);
        if (Disarm != None && Goal != None && Disarm.DisabledBombs.Find(SFXOperationObjective(Goal)) >= 0 &&
            Disarm.NumDisarmsCompleted > InitialCount)
        {
            if (bSentUse && DisabledBy(ActiveOperation, Goal, P))
            { Record('device_disabled_credited', Disarm.NumDisarmsCompleted, "model"); }
            else { Record('device_disabled_actor_unattributed', Disarm.NumDisarmsCompleted, "world"); }
            Release(); return;
        }
    }
    else if (TaskKind == 'Pickup' && SFXEngagement_Retrieve(ActiveOperation).IsCarryingPickup(SFXPawn_Player(P)))
    {
        if (bSentUse && CarriedItem(ActiveOperation, P) == Goal)
        { Record('item_acquired_credited', InitialCount, "model"); }
        else { Record('carrier_confirmed_item_unattributed', InitialCount, "world"); }
        Release(); return;
    }
    else if (TaskKind == 'Dropoff' && SFXEngagement_Retrieve(ActiveOperation).DroppedOffPickups.Length > InitialCount)
    {
        if (CarriedAtRequest != None && DeliveredBy(ActiveOperation, CarriedAtRequest, P))
        {
            Record('item_delivered_credited', SFXEngagement_Retrieve(ActiveOperation).DroppedOffPickups.Length, "model");
            Release(); return;
        }
        if (!SFXEngagement_Retrieve(ActiveOperation).IsCarryingPickup(SFXPawn_Player(P)) ||
            WorldInfo.GameTimeSeconds >= Deadline)
        {
            Record('deposit_count_advanced', SFXEngagement_Retrieve(ActiveOperation).DroppedOffPickups.Length, "world");
            Release(); return;
        }
    }
    CurrentValid = Observe(P, Current, Kind, W, Count, Carrying);
    if (!CurrentValid || W != ActiveOperation || Current != Goal || Kind != TaskKind || Goal.bDeleteMe ||
        WorldInfo.GameTimeSeconds >= Deadline) { Release(); return; }
    if (TaskKind == 'Assassination')
    {
        if (Worker.GetForcedTarget() != Goal) { Release(); return; }
        if (!bFocusObserved && Worker.FireTarget == Goal && Worker.MyBP.IsFiring())
        { bFocusObserved = true; Record('firing_on_designated_target', Count, "model"); }
    }
    else if (TaskKind == 'Upload')
    {
        if (!bMembershipObserved && InUploadZone(W, P))
        { bMembershipObserved = true; Record('native_zone_membership', Count, "world"); }
    }
    else if (TaskKind == 'Escort')
    {
        if (!ReadEscort(W, P, Drone, Radius, Listed, Inside, Arrived) || Drone != Goal)
        { Release(); return; }
        if (Listed && !Inside) { bEscortSawOutside = true; }
        if (bEscortSawOutside && Listed && Inside && !bMembershipObserved)
        { bMembershipObserved = true; Record('escort_zone_entered', Count, "world"); }
        if (Arrived) { Record('escort_drone_arrived', 1, "world"); Release(); return; }
        if (WorldInfo.GameTimeSeconds >= NextEscortMove && EscortStopUU > 0 &&
            VSize(P.Location - Drone.Location) > Radius * 0.85)
        {
            NextEscortMove = WorldInfo.GameTimeSeconds + 2.0;
            if (LeasedMove == None || (Worker.GetActiveCommand() != LeasedMove &&
                Worker.FindCommandOfClass(class'SFXAICmd_MoveToGoal') != LeasedMove))
            {
                LeasedMove = None;
                if (Worker.FindCommandOfClass(class'SFXAICmd_MoveToGoal') == None) { Approach(EscortStopUU); }
            }
        }
    }
    else if ((TaskKind == 'Pickup' || TaskKind == 'Disable') && !bSentUse) { SendUse(); }
}

public event function Destroyed()
{
    CancelAll();
    if (Receipts != None)
    {
        Receipts.Logf("#closed" $ Chr(9) $ Rows);
        Receipts.CloseFile(); Receipts.Destroy(); Receipts = None;
    }
    Super.Destroyed();
}

defaultproperties
{
    bHidden=true
    RemoteRole=ENetRole.ROLE_None
}
