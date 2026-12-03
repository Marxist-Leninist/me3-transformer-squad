class SGIndependentSquadMovement extends Object abstract;

// Resolve original game objective markers so an objective wave uses actual
// coordinates. Unknown or loading waves cannot supply a full policy state.
static final function bool WaveState(SFXAI_Core Bot, SFXGRI GRI,
                                     out bool bOperation, out float ObjectiveDistance)
{
    local SFXWave Wave;
    local Actor Marker;
    local float Dist;
    local bool bActive;
    if (GRI == None || !GRI.bMultiplayer || GRI.IsGameOver() ||
        GRI.WaveCoordinator == None || GRI.WaveCoordinator.WavesAreLoading)
    {
        return false;
    }
    bOperation = GRI.IsOperationWave();
    foreach GRI.WaveCoordinator.ActiveWaves(Wave)
    {
        if (Wave == None || Wave.IsLoading) { return false; }
        if (!Wave.IsActive) { continue; }
        if (Wave.IsA('SFXWave_Operation')) { bOperation = true; }
        else if (!Wave.IsA('SFXWave_Horde')) { return false; }
        bActive = true;
    }
    if (!bActive || !bOperation) { return bActive; }
    if (GRI.MarkerModuleManager == None) { return false; }
    ObjectiveDistance = -1.0;
    foreach GRI.MarkerModuleManager.ActiveMarkerActors(Marker)
    {
        if (Marker == None || Marker.bDeleteMe || !Marker.IsA('SFXOperationObjective')) { continue; }
        Dist = VSize(Marker.Location - Bot.MyBP.Location);
        if (ObjectiveDistance < 0.0 || Dist < ObjectiveDistance) { ObjectiveDistance = Dist; }
    }
    return ObjectiveDistance >= 0.0;
}

// The game keeps both network players and our three local companions as MP
// player-party pawns. Use the private rescue manager's native eligibility and
// reservation checks before choosing the nearest downed target.
static final function ConsiderAlly(SFXPawn_PlayerParty Ally, SFXAI_Core Bot,
                                   SGIndependentSquadRescue Rescue, array<SFXPawn> Roster,
                                   out float NearestSquared, out float DownedSquared,
                                   out SFXPawn_PlayerParty Selected)
{
    local float Dist;
    if (Ally == None || Ally == Bot.MyBP || Ally.bDeleteMe || Ally.bIsDead ||
        Ally.Controller == None || Ally.GetTeamNum() != Bot.MyBP.GetTeamNum() ||
        !Ally.IsA('SFXPawn_PlayerMP') ||
        (!Ally.Controller.IsA('SFXPlayerControllerMP') && Roster.Find(Ally) < 0) ||
        (!Ally.bIsDowned && Ally.Health <= 0))
    {
        return;
    }
    Dist = VSizeSq(Ally.Location - Bot.MyBP.Location);
    if (NearestSquared < 0.0 || Dist < NearestSquared) { NearestSquared = Dist; }
    if (Ally.bIsDowned && (Selected == None || Dist < DownedSquared) &&
        Rescue.CanSelectTarget(Ally))
    {
        Selected = Ally;
        DownedSquared = Dist;
    }
}

static final function SFXPawn LivingAnchor(SFXAI_Core Bot, SFXPawn HostPawn,
                                          array<SFXPawn> Roster, out string RoleName)
{
    local SFXPawn Member;
    local SFXPawn Nearest;
    local float Best;
    local float Dist;
    if (HostPawn != None && !HostPawn.bDeleteMe && !HostPawn.bIsDowned &&
        !HostPawn.bIsDead && HostPawn.Health > 0)
    {
        RoleName = "local player";
        return HostPawn;
    }
    foreach Roster(Member)
    {
        if (Member == None || Member == Bot.MyBP || Member.bDeleteMe || Member.bIsDead ||
            Member.bIsDowned || Member.Health <= 0 || Member.WorldInfo != Bot.WorldInfo ||
            Member.Controller == None || Member.GetTeamNum() != Bot.MyBP.GetTeamNum()) { continue; }
        Dist = VSizeSq(Member.Location - Bot.MyBP.Location);
        if (Nearest == None || Dist < Best) { Nearest = Member; Best = Dist; }
    }
    if (Nearest != None) { RoleName = "living squadmate"; }
    return Nearest;
}

// One genuine enrolled teammate may navigate a far objective into the
// model's trained distance range. This rule never uses or awards an objective.
static final function bool NearestNavigator(SFXAI_Core Bot, Actor Target, name Kind, array<SFXPawn> Members,
                                            SGIndependentSquadRescue Rescue, SGSquadObjectives Objectives)
{
    local SFXPawn Member;
    local SFXPawn Closest;
    local SFXAI_Core Brain;
    local Actor CandidateGoal;
    local name CandidateKind;
    local float Best;
    local float Dist;
    foreach Members(Member)
    {
        if (Member == None || Member.bDeleteMe || Member.bIsDowned || Member.bIsDead || Member.Health <= 0 ||
            Member.WorldInfo != Bot.WorldInfo || Member.GetTeamNum() != Bot.MyBP.GetTeamNum()) { continue; }
        Brain = SFXAI_Core(Member.Controller);
        if (Brain == None || Brain.MyBP != Member || Brain.ObjectiveGoalActor != None || Brain.bDying ||
            Rescue.HasRescue(Brain) || Objectives.HasTask(Brain)) { continue; }
        if (!Objectives.Snapshot(Brain, CandidateGoal, Dist, CandidateKind) ||
            CandidateGoal != Target || CandidateKind != Kind) { continue; }
        if (Closest == None || Dist < Best) { Closest = Member; Best = Dist; }
    }
    return Closest == Bot.MyBP;
}

static final function bool Update(SFXAI_Core Bot, SFXPawn HostPawn, PlayerController HostController,
                                  byte HostTeam, array<SFXPawn> Roster,
                                  SGIndependentSquadRescue Rescue, SGSquadObjectives Objectives, float DistanceScaleUU,
                                  float ArrivalRadiusUU, out float NextDecisionTime,
                                  out int IssuedAction, out float IssuedConfidence, out Actor IssuedTarget,
                                  out string AnchorRole, out string DecisionSource, out string CapturedFeatures,
                                  int Slot)
{
    local SFXTelemetryGameSession Session;
    local SFXGRI GRI;
    local SFXPawn_PlayerParty Ally;
    local SFXPawn_PlayerParty Selected;
    local Pawn Enemy;
    local SFXPawn Anchor;
    local SGHotBank Bank;
    local SGHotCheckpoint Profile;
    local array<float> Features;
    local int HostileCount;
    local int VisibleHostiles;
    local int ActionId;
    local float NearestSquared;
    local float DownedSquared;
    local float Confidence;
    local float MaximumShields;
    local float CurrentShields;
    local float AnchorDistance;
    local float ObjectiveDistance;
    local Actor ObjectiveTarget;
    local name ObjectiveKind;
    local bool bNamedObjective;
    local float Now;
    local bool bOperation;
    local bool FromPolicy;
    local bool bUseCounts;
    local bool Accepted;

    if (Bot == None || int(Bot.Role) != 3 || Bot.MyBP == None ||
        Bot.MyBP.bDeleteMe || Bot.bDying || Bot.MyBP.bIsDowned || Bot.MyBP.Health <= 0 ||
        Bot.WorldInfo == None || Bot.MyBP.Controller != Bot || HostController == None ||
        HostController.bDeleteMe || !HostController.IsLocalPlayerController() ||
        HostController.WorldInfo != Bot.WorldInfo || Bot.WorldInfo.GetALocalPlayerController() != HostController ||
        (HostPawn != None && (HostPawn.Controller != HostController || HostController.Pawn != HostPawn)) ||
        HostTeam != Bot.MyBP.GetTeamNum() ||
        Roster.Length != 3 || Roster.Find(SFXPawn(Bot.MyBP)) < 0 ||
        DistanceScaleUU <= 0 || ArrivalRadiusUU <= 0 ||
        Rescue == None || Rescue.bDeleteMe || Rescue.HasRescue(Bot) ||
        (Objectives != None && !Objectives.bDeleteMe && Objectives.HasTask(Bot)) ||
        Bot.ObjectiveGoalActor != None)
    {
        return false;
    }
    Now = Bot.WorldInfo.GameTimeSeconds;
    NearestSquared = -1.0;
    DownedSquared = -1.0;
    foreach Bot.WorldInfo.AllPawns(class'SFXPawn_PlayerParty', Ally)
    {
        ConsiderAlly(Ally, Bot, Rescue, Roster, NearestSquared, DownedSquared, Selected);
    }
    // An ally down interrupts the six-second movement-order cooldown.
    if (NearestSquared < 0 || (Selected == None && Now < NextDecisionTime)) { return false; }
    NextDecisionTime = Now + 2.0;
    Session = class'SFXTelemetry'.static.GetInstanceGameSession();
    GRI = SFXGRI(Bot.WorldInfo.GRI);
    if (Session == None || !Session.bPrivateGame || GRI == None || GRI.IsGameOver()) { return false; }
    if (Objectives != None && !Objectives.bDeleteMe)
    {
        bNamedObjective = Objectives.Snapshot(Bot, ObjectiveTarget, ObjectiveDistance, ObjectiveKind);
    }
    if (bNamedObjective)
    {
        if (ObjectiveTarget == None || ObjectiveTarget.bDeleteMe || ObjectiveDistance < 0.0) { return false; }
        bOperation = true;
    }
    else if (!WaveState(Bot, GRI, bOperation, ObjectiveDistance)) { return false; }
    MaximumShields = Bot.MyBP.GetMaxShields();
    CurrentShields = Bot.MyBP.GetCurrentShields();
    if (MaximumShields <= 0 || CurrentShields < 0 || CurrentShields > MaximumShields) { return false; }
    foreach Bot.WorldInfo.AllPawns(class'Pawn', Enemy)
    {
        if (Enemy == None || Enemy.bDeleteMe || Enemy.Health <= 0 ||
            Enemy.Controller == None || !Bot.IsHostile(Enemy.Controller)) { continue; }
        HostileCount++;
        if (Enemy.Controller.LineOfSightTo(Bot.MyBP)) { VisibleHostiles++; }
    }
    Anchor = LivingAnchor(Bot, HostPawn, Roster, AnchorRole);
    if (Anchor == None)
    {
        if (Selected == None) { return false; }
        Anchor = Selected;
        AnchorRole = "downed rescue target";
    }
    AnchorDistance = VSize(Anchor.Location - Bot.MyBP.Location);
    Features.Length = 8;
    if (Selected != None)
    {
        Features[0] = 1;
        NearestSquared = DownedSquared;
    }
    Features[1] = FMin(1.0, Sqrt(NearestSquared) / DistanceScaleUU);
    Features[3] = 1;
    if (bOperation)
    {
        Features[2] = 1;
        Features[3] = FMin(1.0, ObjectiveDistance / DistanceScaleUU);
    }
    Features[4] = FMin(1.0, AnchorDistance / DistanceScaleUU);
    if (HostileCount > 0) { Features[5] = float(VisibleHostiles) / float(HostileCount); }
    Features[6] = CurrentShields / MaximumShields;
    Features[7] = 1;
    Bank = Rescue.ModelBank;
    if (Bank != None && !Bank.bDeleteMe) { Profile = Bank.Active; }
    bUseCounts = class'SGME3CountsPolicy'.static.ForSlot(Slot);
    if (bUseCounts)
    {
        if (!class'SGME3CountsPolicy'.static.Predict(Features, ActionId, Confidence, FromPolicy)) { return false; }
    }
    else if (!class'SGME3SquadPolicy'.static.Predict(Features, true, ActionId, Confidence, FromPolicy, Profile)) { return false; }
    CapturedFeatures = Features[0] $ "," $ Features[1] $ "," $ Features[2] $ "," $ Features[3] $ "," $
        Features[4] $ "," $ Features[5] $ "," $ Features[6] $ "," $ Features[7];
    DecisionSource = "reference_guard";
    if (FromPolicy)
    {
        DecisionSource = "transformer";
        if (bUseCounts) { DecisionSource = "agi_counts"; }
    }
    if (FromPolicy && ActionId == 2 && Selected != None)
    {
        Accepted = Rescue.Request(Bot, Selected, ActionId, Confidence);
        IssuedTarget = Selected;
    }
    else if (FromPolicy && ActionId == 3 && bNamedObjective)
    {
        if (bUseCounts)
        {
            Accepted = Objectives.Request(Bot, ActionId, Confidence, IssuedTarget, "agi_counts",
                                          class'SGME3CountsPolicy'.static.PolicyDigest());
        }
        else { Accepted = Objectives.Request(Bot, ActionId, Confidence, IssuedTarget, "transformer"); }
        AnchorRole = string(ObjectiveKind);
    }
    else if (!FromPolicy && bNamedObjective && Selected == None && Features[3] >= 0.65 && Features[5] < 0.55 &&
             Bot.MoveGoal != ObjectiveTarget && NearestNavigator(Bot, ObjectiveTarget, ObjectiveKind, Roster, Rescue, Objectives))
    {
        ActionId = 3;
        Confidence = 0.0;
        DecisionSource = "objective_route_rule";
        IssuedTarget = ObjectiveTarget;
        AnchorRole = string(ObjectiveKind);
        Accepted = class'SFXAICmd_MoveToGoal'.static.MoveToGoal(Bot, ObjectiveTarget,
                       FMin(1000.0, DistanceScaleUU * 0.45), true, true, false);
    }
    else if (FromPolicy && (ActionId == 1 || ActionId == 4) &&
             !Anchor.bIsDowned && !Anchor.bIsDead && Anchor.Health > 0 && AnchorDistance > ArrivalRadiusUU)
    {
        Accepted = class'SFXAICmd_MoveToGoal'.static.MoveToGoal(Bot, Anchor, ArrivalRadiusUU, true, true, false);
        IssuedTarget = Anchor;
    }
    if (Accepted)
    {
        IssuedAction = ActionId;
        IssuedConfidence = Confidence;
        NextDecisionTime = Now + 6.0;
    }
    return Accepted;
}
