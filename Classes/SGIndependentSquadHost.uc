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
struct MoveObservation
{
    var int Count;
    var int Action;
    var name TargetName;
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
    DistanceScaleUU = DistanceScale;
    ArrivalRadiusUU = ArrivalRadius;
    return true;
}

public final function bool SetOrdersEnabled(bool bEnable)
{
    local SFXPawn Member;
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
        bOrdersEnabled = true;
        bModelOrdersEverEnabled = true;
        SetTimer(1.0, true, 'DecideForSquad');
    }
    else
    {
        bOrdersEnabled = false;
        ClearTimer('DecideForSquad');
        if (Rescue != None) { Rescue.CancelAll(); }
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
    local SFXPawn CurrentPawn;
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
        }
        if (class'SGIndependentSquadMovement'.static.Update(Bot, HostPawn, HostController, HostTeam, Squad, Rescue, DistanceScaleUU,
                                                          ArrivalRadiusUU, NextDecisionTime[Index], Action, Confidence, Target, AnchorRole))
        {
            Observations[Index].Count++;
            Observations[Index].IssuedTime = WorldInfo.GameTimeSeconds;
            Observations[Index].Action = Action;
            Observations[Index].Confidence = Confidence;
            Observations[Index].InitialBot = Squad[Index].Location;
            Observations[Index].InitialAnchor = Target.Location;
            Observations[Index].TargetName = Target.Name;
            Observations[Index].AnchorRole = AnchorRole;
            Observations[Index].SampleTime = -1;
            Observations[Index].Displacement = 0;
            Observations[Index].FixedAnchorProgress = 0;
        }
    }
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
    if (Rescue != None && !Rescue.bDeleteMe) { Rescue.CancelAll(); Rescue.Destroy(); }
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
    Mode = " enabled=" $ bOrdersEnabled $ " everEnabled=" $ bModelOrdersEverEnabled $
        " nativeTeacherEligible=" $ IsNativeTeacherEligible(Squad[Slot]);
    if (Rescue != None) { Mode $= " " $ Rescue.Describe(Squad[Slot]); }
    if (O.Count == 0)
    {
        return Squad[Slot].Name $ Mode $ " model orders=0";
    }
    return Squad[Slot].Name $ Mode $ " model orders=" $ O.Count $ " action=" $ O.Action $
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
