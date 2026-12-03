class SGIndependentSquadSpawner extends Actor;

var SFXPawn HostPawn;
var PlayerController OriginalHostPC;
var BioBaseSquad OriginalHostSquad;
var byte OriginalHostTeam;
var SGIndependentSquadSpectatorTarget WatchTargets[3];
var SGIndependentSquadHost Driver;
var array<SFXPawn> Members;
var array<SFXAI_Core> CreatedControllers;
var SFXPawn Templates[3];
var string SlotName[3];
var string SlotState[3];
var int Tries[3];
var bool bCommitted[3];
var bool bHeld[3];
var int ValidationChecks[3];
var bool bValidationWait;
var string LastSnapshot[3];
var string LastActorPath[3];
var string LastAIPath[3];
var vector LastPosition[3];
var FileWriter LifeWriter;
var int LifeRows;
var bool bWriteFailed;
var int EquipTries[3];
var int VisualTries[3];
var bool bBodyReady[3];
var string BodyAsset[3];
var class<SFXAI_Core> BotType;
var class<SFXWeapon> RifleType;
var bool bRequestedEnabled;
var bool bPrepared;
var int LastReadyWave;
var int PositivelyDeadAtWave[3];
var int LastRespawnWave[3];
var bool bModelOrdersEverEnabledInWorld;

static final function bool LocalPrivateHost(Actor Caller, out SFXPawn Host)
{
    local PlayerController PC;
    local SFXGRI GRI;
    local SFXTelemetryGameSession Session;
    if (Caller == None || Caller.WorldInfo == None || int(Caller.Role) != 3)
    {
        return false;
    }
    PC = Caller.WorldInfo.GetALocalPlayerController();
    GRI = SFXGRI(Caller.WorldInfo.GRI);
    Session = class'SFXTelemetry'.static.GetInstanceGameSession();
    if (PC == None || !PC.IsLocalPlayerController() || GRI == None ||
        !GRI.bMultiplayer || GRI.IsGameOver() || Session == None || !Session.bPrivateGame)
    {
        return false;
    }
    Host = SFXPawn(PC.Pawn);
    return Host != None && Host.Controller == PC && !Host.bDeleteMe && Host.Squad != None;
}

// Follow only the original local controller's possessed MP pawn. A spectator
// target is never a replacement host. Team and squad identity remain pinned.
function bool RefreshOwnedHost(out SFXPawn CurrentHost)
{
    if (OriginalHostPC == None || OriginalHostPC.bDeleteMe ||
        OriginalHostPC.WorldInfo != WorldInfo ||
        WorldInfo.GetALocalPlayerController() != OriginalHostPC ||
        !LocalPrivateHost(Self, CurrentHost) ||
        CurrentHost.Controller != OriginalHostPC || OriginalHostPC.Pawn != CurrentHost ||
        !CurrentHost.IsA('SFXPawn_PlayerMP') ||
        CurrentHost.GetTeamNum() != OriginalHostTeam ||
        CurrentHost.Squad != OriginalHostSquad)
    {
        return false;
    }
    HostPawn = CurrentHost;
    if (Driver != None && !Driver.bDeleteMe && Driver.HostController == OriginalHostPC)
    {
        Driver.HostPawn = CurrentHost;
        if (Driver.Rescue != None && !Driver.Rescue.bDeleteMe)
        {
            Driver.Rescue.Host = CurrentHost;
        }
    }
    return true;
}

function Tell(string Text)
{
    local PlayerController PC;
    local LocalPlayer LP;
    if (HostPawn == None) { return; }
    PC = PlayerController(HostPawn.Controller);
    if (PC == None) { return; }
    Text = "SG squad v0.5: " $ Text;
    PC.ClientMessage(Text);
    LP = LocalPlayer(PC.Player);
    if (LP != None && LP.ViewportClient != None && LP.ViewportClient.ViewportConsole != None)
    {
        LP.ViewportClient.ViewportConsole.OutputText(Text);
    }
}

function Life(int Slot, string Event, optional string Reason)
{
    local SFXPawn Member;
    local SFXAI_Core AI;
    local string T;
    local SFXGRI GRI;
    local int Wave;
    local bool bGameOver;
    local string ActorState;
    local string PawnPRI;
    local string CurrentController;
    local string CurrentOwner;
    local string CurrentSquad;
    local string Body;
    local string Gun;
    local int Team;
    local float HP;
    local bool Down;
    local bool Dead;
    if (Slot < 0 || Slot >= 3 || Members.Length != 3 || LifeRows >= 120 || bWriteFailed) return;
    if (LifeWriter == None)
    {
        if (bDeleteMe || OriginalHostPC == None || WorldInfo == None) return;
        LifeWriter = Spawn(class'FileWriter', Self);
        if (LifeWriter == None || !LifeWriter.OpenFile("SGSquadLifecycle", 0, "tsv", true, false))
        {
            bWriteFailed = true;
            if (LifeWriter != None) { LifeWriter.Destroy(); LifeWriter = None; }
            return;
        }
        T = Chr(9);
        LifeWriter.Logf("schema" $ T $ "map" $ T $ "world" $ T $ "t" $ T $ "slot" $ T $ "kit" $ T $
            "event" $ T $ "reason" $ T $ "committed" $ T $ "tries" $ T $ "pawn" $ T $ "recordedAI" $ T $
            "actualController" $ T $ "owner" $ T $ "PRI" $ T $ "team" $ T $ "expectedTeam" $ T $ "squad" $ T $
            "state" $ T $ "health" $ T $ "down" $ T $ "dead" $ T $ "position" $ T $ "body" $ T $ "weapon" $ T $ "wave" $ T $ "gameOver");
    }
    T = Chr(9);
    Wave = -1;
    GRI = SFXGRI(WorldInfo.GRI);
    if (GRI != None)
    {
        bGameOver = GRI.IsGameOver();
        if (GRI.WaveCoordinator != None) Wave = GRI.WaveCoordinator.GetFriendlyCurrentWaveNumber();
    }
    Member = Members[Slot];
    AI = CreatedControllers[Slot];
    Team = -1;
    if (Member != None && !Member.bDeleteMe)
    {
        LastActorPath[Slot] = PathName(Member);
        LastPosition[Slot] = Member.Location;
        ActorState = string(Member.GetStateName());
        CurrentController = PathName(Member.Controller);
        CurrentOwner = PathName(Member.Owner);
        CurrentSquad = PathName(Member.Squad);
        if (Member.PlayerReplicationInfo != None) PawnPRI = PathName(Member.PlayerReplicationInfo);
        Team = Member.GetTeamNum();
        HP = Member.Health;
        Down = Member.bIsDowned;
        Dead = Member.bIsDead;
        if (Member.Mesh != None) Body = PathName(Member.Mesh.SkeletalMesh);
        Gun = PathName(Member.Weapon);
    }
    if (AI != None && !AI.bDeleteMe) LastAIPath[Slot] = PathName(AI);
    LifeWriter.Logf("sg-squad-life-v1" $ T $ GetURLMap() $ T $ PathName(WorldInfo) $ T $ WorldInfo.GameTimeSeconds $
        T $ Slot $ T $ SlotName[Slot] $ T $ Event $ T $ Reason $ T $ bCommitted[Slot] $ T $ Tries[Slot] $
        T $ LastActorPath[Slot] $ T $ LastAIPath[Slot] $ T $ CurrentController $ T $ CurrentOwner $ T $ PawnPRI $
        T $ Team $ T $ OriginalHostTeam $ T $ CurrentSquad $ T $ ActorState $ T $ HP $ T $ Down $ T $ Dead $
        T $ LastPosition[Slot] $ T $ Body $ T $ Gun $ T $ Wave $ T $ bGameOver);
    LifeRows++;
}

function string BoundState(int Slot)
{
    local SFXPawn Member;
    local SFXAI_Core AI;
    Member = Members[Slot];
    AI = CreatedControllers[Slot];
    if (Member == None || Member.bDeleteMe) return "external_pawn_disappearance";
    if (Member.WorldInfo != WorldInfo) return "different_world";
    if (Member.bIsDead) return "permanent_death";
    if (Member.bIsDowned) return "downed_alive";
    if (Member.Health <= 0) return "health_transition";
    if (AI == None || AI.bDeleteMe) return "recorded_controller_missing";
    if (Member.Controller != AI || AI.Pawn != Member || AI.MyBP != Member) return "possession_mismatch";
    if (Member.GetTeamNum() != OriginalHostTeam) return "team_mismatch";
    if (Member.Squad != OriginalHostSquad) return "squad_mismatch";
    return "bound";
}

function InspectCommitted(int Slot)
{
    local SFXPawn Member;
    local SFXAI_Core AI;
    local string Status;
    Status = BoundState(Slot);
    Member = Members[Slot];
    AI = CreatedControllers[Slot];
    if (Member != None && !Member.bDeleteMe) LastPosition[Slot] = Member.Location;
    if (Status != LastSnapshot[Slot])
    {
        Life(Slot, Status, LastSnapshot[Slot]);
        LastSnapshot[Slot] = Status;
        ValidationChecks[Slot] = 0;
    }
    // Only repair the existing standing, positively possessed owned actor.
    // Unknown possession, death and downed transitions keep the slot reserved.
    if (Status == "team_mismatch" || Status == "squad_mismatch")
    {
        if (ValidationChecks[Slot] < 3) ValidationChecks[Slot]++;
        if (ValidationChecks[Slot] == 2)
        {
            Life(Slot, "postbind_retry_in_place", Status);
            if (Status == "team_mismatch") AI.SetTeam(int(OriginalHostTeam));
            if (Member.Controller == AI && AI.Pawn == Member && AI.MyBP == Member &&
                Member.Squad != OriginalHostSquad && OriginalHostSquad != None) OriginalHostSquad.AddMember(Member, false);
        }
    }
}

function Report()
{
    local int Slot;
    local string Details;
    for (Slot = 0; Slot < 3; Slot++)
    {
        Details = SlotName[Slot] $ ": " $ SlotState[Slot];
        if (Members.Length == 3 && Members[Slot] != None)
        {
            Details $= " pawn=" $ Members[Slot].Name $ " weapon=" $ Members[Slot].Weapon;
            Details $= " hidden=" $ Members[Slot].bHidden $ " bodyReady=" $ bBodyReady[Slot];
            if (Members[Slot].Mesh != None)
            {
                Details $= " mesh=" $ Members[Slot].Mesh.SkeletalMesh $ " attached=" $ Members[Slot].Mesh.bAttached;
            }
            if (Members[Slot].Controller != None)
            {
                Details $= " ai=" $ Members[Slot].Controller.Name;
            }
        }
        if (Driver != None)
        {
            Details $= " " $ Driver.DescribeSlot(Slot);
        }
        Tell(Details);
    }
}

function bool Prepare()
{
    local int Slot;
    local string Asset[3];
    SlotName[0] = "Turian Soldier";
    SlotName[1] = "Quarian Engineer";
    SlotName[2] = "Krogan Soldier";
    Asset[0] = "BioChar_MPPlayers.Archetypes.Soldier.Turian_Soldier2";
    Asset[1] = "BioChar_MPPlayers.Archetypes.Engineer.Quarian_Engineer";
    Asset[2] = "BioChar_MPPlayers.Archetypes.Soldier.Krogan_Soldier";
    BodyAsset[0] = "BIOG_MP_ENG_TUR.MP_ENG_TUR_MDL";
    BodyAsset[1] = "BIOG_MP_ENG_QRN.MP_ENG_QRN_MDL";
    BodyAsset[2] = "BIOG_MP_SOL_KRO.MP_SOL_KRO_MDL";
    Members.Length = 3;
    CreatedControllers.Length = 3;
    BotType = class<SFXAI_Core>(class'SFXEngine'.static.LoadSeekFreeObjectBlocking("SFXGameContent.SFXAI_AutoBot", class'Class'));
    RifleType = class<SFXWeapon>(class'SFXEngine'.static.LoadSeekFreeObjectBlocking("SFXGameContent.SFXWeapon_AssaultRifle_Avenger", class'Class'));
    if (BotType == None || RifleType == None) { Tell("stock controller or rifle unavailable"); return false; }
    for (Slot = 0; Slot < 3; Slot++)
    {
        Templates[Slot] = SFXPawn(class'SFXEngine'.static.LoadSeekFreeObjectBlocking(Asset[Slot], class'SFXPawn'));
        if (Templates[Slot] == None) { Tell(SlotName[Slot] $ " template unavailable"); return false; }
        SlotState[Slot] = "waiting for a clear position";
    }
    return true;
}

// Names describe the assigned policy, not a guarantee that every guarded
// action is model-selected. Stock mode restores the original class names.
function UpdatePolicyNames()
{
    local int I;
    local string DisplayName;
    local SFXAI_Core AI;
    for (I = 0; I < 3; I++)
    {
        if (!AliveMember(I)) { continue; }
        AI = CreatedControllers[I];
        if (AI.PlayerReplicationInfo == None || !AI.PlayerReplicationInfo.bBot) { continue; }
        DisplayName = SlotName[I];
        if (Driver != None && !Driver.bDeleteMe && Driver.bOrdersEnabled)
        {
            if (class'SGME3CountsPolicy'.static.ForSlot(I)) { DisplayName = "AGI Counts"; }
            else { DisplayName = "Transformer " $ I; }
        }
        AI.PlayerReplicationInfo.SetPlayerName(DisplayName);
    }
}

function BeginSquad(bool bEnabled)
{
    local int Slot;
    bRequestedEnabled = bEnabled;
    if (OriginalHostPC == None && HostPawn != None && HostPawn.Controller != None &&
        HostPawn.Controller.IsLocalPlayerController())
    {
        OriginalHostPC = PlayerController(HostPawn.Controller);
        OriginalHostSquad = HostPawn.Squad;
        OriginalHostTeam = HostPawn.GetTeamNum();
    }
    if (!bPrepared) { bPrepared = Prepare(); }
    if (!bPrepared) { return; }
    if (Driver != None && !Driver.bDeleteMe)
    {
        if (!Driver.SetOrdersEnabled(bEnabled)) { Tell("requested model change declined by driver"); }
        UpdatePolicyNames();
        Report();
        return;
    }
    if (IsTimerActive('AdvanceEnrollment')) { Report(); return; }
    for (Slot = 0; Slot < 3; Slot++)
    {
        if (!bCommitted[Slot] && !bHeld[Slot] && !AliveMember(Slot))
        {
            ReleaseSlot(Slot, "retry_before_commit");
            if (!bHeld[Slot]) Tries[Slot] = 0;
        }
        EquipTries[Slot] = 0;
        VisualTries[Slot] = 0;
    }
    Tell("enrolling three allies; accepted allies remain if another slot cannot spawn.");
    SetTimer(0.65, true, 'AdvanceEnrollment');
}

function bool AliveMember(int Slot)
{
    return Members[Slot] != None && !Members[Slot].bDeleteMe && Members[Slot].WorldInfo == WorldInfo &&
           CreatedControllers[Slot] != None && !CreatedControllers[Slot].bDeleteMe &&
           CreatedControllers[Slot].MyBP == Members[Slot] && CreatedControllers[Slot].Pawn == Members[Slot] &&
           Members[Slot].Controller == CreatedControllers[Slot] && Members[Slot].GetTeamNum() == OriginalHostTeam &&
           Members[Slot].Squad == OriginalHostSquad;
}

// Only this slot's actor and its own controller may be released. Never roll
// back a successfully created sibling because a subsequent slot hit geometry.
function ReleaseSlot(int Slot, string Reason, optional bool bWorldCleanup, optional bool bOwnedWaveReplacement)
{
    local SFXPawn Member;
    local SFXAI_Core AI;
    if (Members.Length != 3 || CreatedControllers.Length != 3) { return; }
    if (bCommitted[Slot] && !bWorldCleanup && !bOwnedWaveReplacement)
    {
        Life(Slot, "committed_release_blocked", Reason);
        return;
    }
    if (WatchTargets[Slot] != None && !WatchTargets[Slot].bDeleteMe) { WatchTargets[Slot].Destroy(); }
    WatchTargets[Slot] = None;
    Member = Members[Slot];
    AI = CreatedControllers[Slot];
    // Pawn.PossessedBy changes Owner to the AI. The exact recorded slot
    // plus the current controller identity establish which pawn we own.
    if (Member != None && !Member.bDeleteMe && Member != HostPawn &&
        PlayerController(Member.Controller) == None &&
        (Member.Controller == AI || Member.Owner == Self || Member.Controller == None))
    {
        Life(Slot, "own_pre_destroy", Reason);
        if (OriginalHostSquad != None && Member.Squad == OriginalHostSquad)
        {
            OriginalHostSquad.RemoveMember(Member);
        }
        if (!Member.Destroy())
        {
            Life(Slot, "own_destroy_declined", Reason);
            bHeld[Slot] = true;
            return;
        }
    }
    else if (Member != None && !Member.bDeleteMe)
    {
        // A pawn with different ownership cannot safely be replaced while it
        // exists. Never take possession or create a second pawn for this slot.
        Life(Slot, "unmanaged_slot_reserved", Reason);
        bHeld[Slot] = true;
        return;
    }
    if (AI != None && !AI.bDeleteMe && (AI.Pawn == None || AI.Pawn == Member))
    {
        AI.Destroy();
    }
    bBodyReady[Slot] = false;
    VisualTries[Slot] = 0;
    EquipTries[Slot] = 0;
    Members[Slot] = None;
    CreatedControllers[Slot] = None;
}

function bool SpawnSlot(int Slot)
{
    local float Radius;
    local rotator Heading;
    local vector Position;
    local SFXPawn Member;
    local SFXAI_Core AI;
    local SFXAI_Core DefaultAI;
    local SFXPawn_PlayerParty Party;
    local SFXGRI GRI;
    local int Attempt;
    Attempt = Tries[Slot];
    Tries[Slot]++;
    Heading.Yaw = HostPawn.Rotation.Yaw + (Slot * 21845) + 8192 + (Attempt * 8192);
    Radius = 170.0 + float(Attempt / 4) * 95.0;
    Position = HostPawn.Location + vector(Heading) * Radius;
    Member = Spawn(Templates[Slot].Class, Self,, Position, HostPawn.Rotation, Templates[Slot], false, true);
    if (Member == None) { SlotState[Slot] = "no clear spawn point on attempt " $ Tries[Slot]; LastPosition[Slot] = Position; Life(Slot, "spawn_declined", SlotState[Slot]); return false; }
    Members[Slot] = Member;
    Life(Slot, "spawned_before_possession");
    DefaultAI = SFXAI_Core(Member.Controller);
    if (Member.Controller != None && DefaultAI == None)
    {
        SlotState[Slot] = "unexpected controller " $ Member.Controller.Class;
        Tries[Slot] = 8;
        ReleaseSlot(Slot, SlotState[Slot]);
        return false;
    }
    if (DefaultAI != None && !DefaultAI.IsA('SFXAI_AutoBot'))
    {
        if (DefaultAI.Pawn != Member)
        {
            SlotState[Slot] = "default AI owned another pawn";
            ReleaseSlot(Slot, SlotState[Slot]);
            return false;
        }
        DefaultAI.UnPossess();
        DefaultAI.Destroy();
        DefaultAI = None;
    }
    AI = DefaultAI;
    if (AI == None)
    {
        AI = Spawn(BotType, Self,, Member.Location, Member.Rotation);
        if (AI == None) { SlotState[Slot] = "stock controller spawn failed"; ReleaseSlot(Slot, SlotState[Slot]); return false; }
        CreatedControllers[Slot] = AI;
        AI.Possess(Member, false);
    }
    else { CreatedControllers[Slot] = AI; }
    AI.SetTeam(int(HostPawn.GetTeamNum()));
    HostPawn.Squad.AddMember(Member, false);
    if (!AliveMember(Slot))
    {
        SlotState[Slot] = "possession/team did not bind; hostTeam=" $ HostPawn.GetTeamNum() $
                          " botTeam=" $ Member.GetTeamNum() $ " controller=" $ Member.Controller;
        ReleaseSlot(Slot, SlotState[Slot]);
        return false;
    }
    // PlayerMP begins invulnerable and normally releases this through the
    // network player's PRI initialization. A local NPC has no MP client PRI.
    Party = SFXPawn_PlayerParty(Member);
    GRI = SFXGRI(WorldInfo.GRI);
    if (Party != None && Party.bRecentlyResurrected && !Party.IsTimerActive('ResurrectionTimer') &&
        (Party.PlayerReplicationInfo == None || !Party.PlayerReplicationInfo.IsA('SFXPRIMP')) &&
        GRI != None && GRI.DifficultyHandler != None)
    {
        Party.SetTimer(FMax(0.1, Party.fPostResInvulnerability), false, 'ResurrectionTimer');
    }
    if (AI.PlayerReplicationInfo != None)
    {
        AI.PlayerReplicationInfo.bBot = true;
        AI.PlayerReplicationInfo.SetPlayerName(SlotName[Slot]);
    }
    bCommitted[Slot] = true;
    Life(Slot, "enrollment_committed");
    if (!IsTimerActive('RefreshWatchTargets')) { SetTimer(0.5, true, 'RefreshWatchTargets'); }
    SlotState[Slot] = "actor and team verified";
    Tell(SlotName[Slot] $ " enrolled as " $ Member.Name);
    return true;
}

// PlayerMP hides its body while waiting for a network player's MP PRI.
// AI teammates have their own recorded controller and no network client.
function bool ShowOwnedMember(int Slot)
{
    local SFXPawn Member;
    local SFXPawn Template;
    local SFXAI_Core AI;
    local SkeletalMesh Body;
    Member = Members[Slot];
    Template = Templates[Slot];
    AI = CreatedControllers[Slot];
    if (!AliveMember(Slot) || HostPawn == Member || Member == Template || Template == None ||
        (Member.Owner != Self && Member.Owner != AI) || Member.WorldInfo != HostPawn.WorldInfo ||
        Member.WorldInfo.bIsLobbyLevel || int(Member.Role) != 3 || Member.Squad != HostPawn.Squad ||
        Member.bIsDowned || Member.Health <= 0 || Member.Mesh == None || Member.Mesh == Template.Mesh)
    {
        return false;
    }
    if (Member.Mesh.SkeletalMesh == None)
    {
        if (Template.Mesh != None) { Body = Template.Mesh.SkeletalMesh; }
        if (Body == None)
        {
            Body = SkeletalMesh(class'SFXEngine'.static.LoadSeekFreeObjectBlocking(BodyAsset[Slot], class'SkeletalMesh'));
        }
        if (Body == None) { return false; }
        Member.Mesh.SetSkeletalMesh(Body);
    }
    if (!Member.Mesh.bAttached) { Member.AttachComponent(Member.Mesh); }
    Member.SetOnlyOwnerSee(false);
    Member.Mesh.SetOnlyOwnerSee(false);
    Member.Mesh.SetOwnerNoSee(false);
    Member.Mesh.SetHidden(false);
    Member.SetHidden(false);
    return Member.Mesh.bAttached && !Member.Mesh.HiddenGame && !Member.bHidden &&
           !Member.Mesh.bOwnerNoSee && !Member.Mesh.bOnlyOwnerSee && !Member.bOnlyOwnerSee;
}

function ConfirmEquipment(int Slot)
{
    local SFXPawn Member;
    local SFXWeapon Rifle;
    Member = Members[Slot];
    if (Member.Weapon != None) { SlotState[Slot] = "native AI active, weapon equipped"; return; }
    if (EquipTries[Slot] >= 3) { SlotState[Slot] = "native AI active, weapon not confirmed"; return; }
    EquipTries[Slot]++;
    if (Member.InvManager == None) { SlotState[Slot] = "inventory manager pending"; return; }
    Rifle = SFXWeapon(Member.FindInventoryType(RifleType));
    if (Rifle == None) { Member.CreateWeapon(RifleType, true); Rifle = SFXWeapon(Member.FindInventoryType(RifleType)); }
    if (Member.Weapon == None && Rifle != None) { Member.SetWeaponImmediately(Rifle); }
    if (Member.Weapon != None) { SlotState[Slot] = "native AI active, weapon equipped"; }
    else { SlotState[Slot] = "native AI active, checking equip"; }
}

function AdvanceEnrollment()
{
    local int Slot;
    local int Enrolled;
    local bool Pending;
    local bool SpawnAttempted;
    local SFXPawn CurrentHost;
    if (!RefreshOwnedHost(CurrentHost))
    {
        ClearTimer('AdvanceEnrollment');
        Tell("private wave or original host ended");
        return;
    }
    for (Slot = 0; Slot < 3; Slot++)
    {
        if (!AliveMember(Slot))
        {
            if (bCommitted[Slot])
            {
                bValidationWait = true;
                SlotState[Slot] = "committed slot reserved: " $ BoundState(Slot);
                continue;
            }
            if (!bHeld[Slot] && Tries[Slot] < 8)
            {
                Pending = true;
                if (!SpawnAttempted)
                {
                    SpawnAttempted = true;
                    if (Members[Slot] != None || CreatedControllers[Slot] != None) { ReleaseSlot(Slot, "retry_before_commit"); }
                    if (!bHeld[Slot] && !SpawnSlot(Slot) && (Tries[Slot] == 1 || Tries[Slot] == 8))
                    {
                        Tell(SlotName[Slot] $ ": " $ SlotState[Slot]);
                    }
                }
            }
        }
        else
        {
            if (Members[Slot].bIsDowned || Members[Slot].bIsDead || Members[Slot].Health <= 0)
            {
                bValidationWait = true;
                SlotState[Slot] = "committed slot reserved: " $ BoundState(Slot);
                continue;
            }
            Enrolled++;
            ConfirmEquipment(Slot);
            if (!bBodyReady[Slot] && VisualTries[Slot] < 4)
            {
                VisualTries[Slot]++;
                bBodyReady[Slot] = ShowOwnedMember(Slot);
                if (!bBodyReady[Slot] && VisualTries[Slot] < 4) { Pending = true; }
            }
            if (Members[Slot].Weapon == None && EquipTries[Slot] < 3) { Pending = true; }
            if (Driver != None && !Driver.bDeleteMe && Driver.Squad.Length == 3 &&
                Driver.Squad[Slot] != Members[Slot])
            {
                if (bBodyReady[Slot] && Members[Slot].Weapon != None)
                {
                    if (Driver.RebindOwnedSlot(Slot, Members[Slot]))
                    {
                        UpdatePolicyNames();
                        Life(Slot, "driver_slot_rebound", "same driver and policy slot retained");
                    }
                    else { Pending = true; }
                }
                else if (VisualTries[Slot] < 4 || EquipTries[Slot] < 3) { Pending = true; }
            }
        }
    }
    if (Enrolled == 3 && !Pending && (Driver == None || Driver.bDeleteMe))
    {
        bValidationWait = false;
        Driver = Spawn(class'SGIndependentSquadHost', Self);
        if (Driver != None && Driver.BindSquad(HostPawn, Members, 2000.0, 160.0))
        {
            Driver.bModelOrdersEverEnabled = bModelOrdersEverEnabledInWorld;
            if (!Driver.SetOrdersEnabled(bRequestedEnabled)) { Tell("requested model change declined by driver"); }
            UpdatePolicyNames();
            Tell("three allies enrolled, model orders enabled=" $ Driver.bOrdersEnabled);
        }
        else
        {
            if (Driver != None) { Driver.Destroy(); Driver = None; }
            Tell("decision driver unavailable; native allies retained. Repeat command to retry.");
        }
    }
    if (!Pending) { ClearTimer('AdvanceEnrollment'); Report(); }
}

// Re-enroll only positively identified dead bots, at most once per slot
// in a strictly later playable wave. Unknown or living/downed pawns are
// reserved; the native revive path remains authoritative for the downed.
function ObserveWaveRespawns(SFXGRI GRI)
{
    local int I;
    local int Wave;
    local int ObservedDeathWave;
    local SFXPawn Member;
    local SFXPawn LiveHost;
    local SFXAI_Core AI;
    local bool bQueued;
    if (WorldInfo.bIsLobbyLevel || GRI.WaveCoordinator == None)
    {
        return;
    }
    if (Driver != None && !Driver.bDeleteMe && Driver.bModelOrdersEverEnabled)
    {
        bModelOrdersEverEnabledInWorld = true;
    }
    Wave = GRI.WaveCoordinator.GetFriendlyCurrentWaveNumber();
    ObservedDeathWave = Max(Wave, LastReadyWave);
    for (I = 0; I < 3; I++)
    {
        if (!bCommitted[I]) { continue; }
        Member = Members[I];
        if (Member != None && !Member.bDeleteMe && Member.WorldInfo == WorldInfo)
        {
            if (ObservedDeathWave > 0 && Member.bIsDead && Member != HostPawn &&
                (Member.Controller == None || Member.Controller == CreatedControllers[I]))
            {
                if (PositivelyDeadAtWave[I] == 0) { PositivelyDeadAtWave[I] = ObservedDeathWave; }
            }
            else if (!Member.bIsDead) { PositivelyDeadAtWave[I] = 0; }
        }
    }
    if (GRI.WaveCoordinator.WavesAreLoading) { return; }
    if (Wave <= 0 || Wave < LastReadyWave) { return; }
    LastReadyWave = Wave;
    if (!RefreshOwnedHost(LiveHost) ||
        LiveHost.bIsDead || LiveHost.bIsDowned || LiveHost.Health <= 0 ||
        LiveHost.Squad != OriginalHostSquad || LiveHost.GetTeamNum() != OriginalHostTeam)
    {
        return;
    }
    for (I = 0; I < 3; I++)
    {
        // A host death may have paused enrollment between releasing the old
        // pawn and attaching the replacement. Resume only exact owned slots.
        if (!bCommitted[I])
        {
            if (!bHeld[I] && Tries[I] < 8) { bQueued = true; }
            continue;
        }
        if (Driver != None && !Driver.bDeleteMe && Driver.Squad.Length == 3 &&
            Driver.Squad[I] != Members[I] && AliveMember(I) &&
            !Members[I].bIsDead && !Members[I].bIsDowned && Members[I].Health > 0)
        {
            bQueued = true;
        }
        if (PositivelyDeadAtWave[I] == 0 ||
            PositivelyDeadAtWave[I] >= Wave || LastRespawnWave[I] >= Wave)
        {
            continue;
        }
        Member = Members[I];
        AI = CreatedControllers[I];
        if (Member != None && !Member.bDeleteMe &&
            (!Member.bIsDead || Member == HostPawn || Member.WorldInfo != WorldInfo ||
             (Member.Controller != None && Member.Controller != AI)))
        {
            continue;
        }
        if (AI != None && !AI.bDeleteMe && AI.Pawn != None && AI.Pawn != Member) { continue; }
        LastRespawnWave[I] = Wave;
        Life(I, "wave_respawn_requested", "confirmed death in prior wave");
        ReleaseSlot(I, "replace_confirmed_dead_at_wave", false, true);
        if (Members[I] != None || CreatedControllers[I] != None) { continue; }
        PositivelyDeadAtWave[I] = 0;
        bCommitted[I] = false;
        bHeld[I] = false;
        Tries[I] = 0;
        ValidationChecks[I] = 0;
        bQueued = true;
    }
    if (bQueued)
    {
        // Surviving slots keep their driver, commands and model-bank identity.
        // Each replacement is rebound independently after its own enrollment.
        if (!IsTimerActive('AdvanceEnrollment')) { SetTimer(0.65, true, 'AdvanceEnrollment'); }
    }
}

public final function RefreshWatchTargets()
{
    local int I;
    local SFXPawn Member;
    local SFXAI_Core AI;
    local SFXGRI GRI;
    local SFXTelemetryGameSession Session;
    local bool Active;
    GRI = SFXGRI(WorldInfo.GRI);
    Session = class'SFXTelemetry'.static.GetInstanceGameSession();
    Active = int(Role) == 3 && OriginalHostPC != None && !OriginalHostPC.bDeleteMe &&
             OriginalHostPC.WorldInfo == WorldInfo && OriginalHostPC.IsLocalPlayerController() &&
             GRI != None && GRI.bMultiplayer && !GRI.IsGameOver() && Session != None && Session.bPrivateGame;
    for (I = 0; I < Members.Length; I++)
    {
        if (bCommitted[I])
        {
            if (Active) { InspectCommitted(I); }
            else { Life(I, "private_world_ended", LastSnapshot[I]); }
        }
        Member = Members[I];
        AI = CreatedControllers[I];
        if (!Active || Member == None || Member.bDeleteMe || Member.WorldInfo != WorldInfo ||
            Member.bIsDead || Member.bIsDowned || Member.Health <= 0 ||
            AI == None || AI.bDeleteMe || AI.bDying || AI.MyBP != Member || AI.Pawn != Member ||
            Member.Controller != AI || Member.GetTeamNum() != OriginalHostTeam || Member.Squad != OriginalHostSquad)
        {
            if (WatchTargets[I] != None && !WatchTargets[I].bDeleteMe) { WatchTargets[I].Destroy(); }
            WatchTargets[I] = None;
        }
        else if (WatchTargets[I] == None || WatchTargets[I].bDeleteMe)
        {
            WatchTargets[I] = Spawn(class'SGIndependentSquadSpectatorTarget', OriginalHostPC);
            if (WatchTargets[I] != None)
            {
                WatchTargets[I].Tag = 'SGIndependentSquadWatchTarget';
                WatchTargets[I].Instigator = Member;
            }
        }
    }
    if (Active && bValidationWait && Driver == None && !IsTimerActive('AdvanceEnrollment') &&
        bCommitted[0] && bCommitted[1] && bCommitted[2] &&
        BoundState(0) == "bound" && BoundState(1) == "bound" && BoundState(2) == "bound")
    {
        bValidationWait = false;
        SetTimer(0.65, true, 'AdvanceEnrollment');
    }
    if (Active) { ObserveWaveRespawns(GRI); }
    else { ClearTimer('RefreshWatchTargets'); }
}

public event function Destroyed()
{
    local int Slot;
    ClearTimer('RefreshWatchTargets');
    ClearTimer('AdvanceEnrollment');
    if (Driver != None && !Driver.bDeleteMe) { Driver.Destroy(); }
    for (Slot = 0; Slot < Members.Length; Slot++)
    {
        Life(Slot, "spawner_teardown", LastSnapshot[Slot]);
        ReleaseSlot(Slot, "spawner_teardown", true);
    }
    if (LifeWriter != None) { LifeWriter.CloseFile(); LifeWriter.Destroy(); LifeWriter = None; }
    Super.Destroyed();
}

defaultproperties
{
    RemoteRole=ENetRole.ROLE_None
    bHidden=true
    bCollideActors=false
    bBlockActors=false
}
