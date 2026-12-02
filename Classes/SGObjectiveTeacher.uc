class SGObjectiveTeacher extends Actor;

// Passive, bounded samples. An aggregate wave counter never names the actor
// responsible for a deposit or kill. Names come from actual game objects.
struct Frame
{
    var SFXPawn P;
    var Controller C;
    var SFXAI_Core AI;
    var SFXWave Wave;
    var Actor Goal;
    var Actor Item;
    var name Kind;
    var GameAICommand Command;
    var string Values;
    var string Origin;
    var float PreT;
    var float CmdT;
    var vector Start;
    var vector FrozenGoal;
    var bool Carrying;
    var bool InZone;
    var bool ListedForEscort;
    var bool NamedCreditPending;
    var int Count;
};
struct ItemWatch
{
    var SFXWave Wave;
    var Actor Item;
    var float BeforeT;
    var bool Emitted;
};
var array<ItemWatch> Items;
var Frame Last[4];
var Frame Pending[3];
var Frame CreditWatch[3];
var SGNativeTeacherObserver ParentTeacher;
var SGIndependentSquadHost Driver;
var array<string> Seen;
var FileWriter Writer;
var string Session;
var int Written;
var float OpenedAt;
var bool bOpen;

public final function bool Open(SGNativeTeacherObserver ParentObs)
{
    if (ParentObs == None || ParentObs.bDeleteMe || ParentObs.Host == None || int(Role) != 3) { return false; }
    ParentTeacher = ParentObs;
    OpenedAt = WorldInfo.GameTimeSeconds;
    SetTimer(0.5, true, 'Sample');
    return true;
}

function bool OpenWriter()
{
    local string D;
    if (Writer != None) { return bOpen; }
    Writer = Spawn(class'FileWriter', Self);
    if (Writer == None || !Writer.OpenFile("SGObjectiveTeacher", 0, "tsv", true, false))
    {
        ClearTimer('Sample');
        return false;
    }
    D = Chr(9);
    Session = ParentTeacher.Session;
    Writer.Logf("schema" $ D $ "session" $ D $ "seq" $ D $ "map" $ D $ "wave" $ D $ "kind" $ D $
        "origin" $ D $ "actor" $ D $ "controller" $ D $ "cmd_instance" $ D $ "cmd_class" $ D $ "goal" $ D $
        "objective" $ D $ "credited_actor" $ D $ "pre_t" $ D $ "cmd_t" $ D $ "result_t" $ D $ "features" $ D $
        "metric" $ D $ "before" $ D $ "after" $ D $ "outcome" $ D $ "clean" $ D $ "item" $ D $ "displacement_uu");
    bOpen = true;
    return true;
}

function string Family(name Kind)
{
    if (Kind == 'Assassination') return "assassination";
    if (Kind == 'Pickup') return "retrieve_pickup";
    if (Kind == 'Dropoff') return "retrieve_deposit";
    if (Kind == 'Upload') return "hack";
    if (Kind == 'Disable') return "disable";
    if (Kind == 'Escort') return "escort";
    return "";
}

function bool Capture(SFXPawn P, bool bHuman, out Frame F)
{
    local SFXPawn_PlayerParty Ally;
    local SFXPawn Anchor;
    local Pawn Enemy;
    local SFXAI_Core EnemyAI;
    local float Nearest;
    local float Down;
    local float Dist;
    local float Shield;
    local float MaxShield;
    local float Exposure;
    local int Hostiles;
    local int Visible;
    local int IsDown;
    if (P == None || P.bDeleteMe || P.bIsDead || P.bIsDowned || P.Health <= 0 || P.Controller == None ||
        Driver == None || Driver.Objectives == None || Driver.DistanceScaleUU <= 0 || Driver.Rescue == None)
        return false;
    F.P = P;
    F.C = P.Controller;
    if (bHuman)
    {
        if (P != ParentTeacher.Host || Driver.HostController != P.Controller ||
            !P.Controller.IsLocalPlayerController() || !P.Controller.IsA('SFXPlayerControllerMP')) return false;
        F.Origin = "human_demo";
    }
    else
    {
        F.AI = SFXAI_Core(P.Controller);
        if (F.AI == None || F.AI.MyBP != P || F.AI.bDying || !Driver.IsNativeTeacherEligible(P)) return false;
        F.Command = F.AI.GetActiveCommand();
        F.Origin = "stock_ai";
        Anchor = ParentTeacher.Host;
    }
    if (!Driver.Objectives.Observe(P, F.Goal, F.Kind, F.Wave, F.Count, F.Carrying) ||
        F.Goal == None || F.Goal.bDeleteMe || F.Wave == None || !F.Wave.IsActive || F.Wave.IsLoading ||
        !F.Wave.IsA('SFXWave_Operation') || Family(F.Kind) == "") return false;
    if (F.Kind == 'Assassination' && (SFXPawn(F.Goal) == None || SFXPawn(F.Goal).Health <= 0)) return false;
    if (F.Kind == 'Upload') { F.InZone = Driver.Objectives.InUploadZone(F.Wave,P); }
    if (F.Kind == 'Escort')
    {
        if (!Driver.Objectives.EscortMembership(F.Wave, P, F.Goal, F.ListedForEscort, F.InZone))
        {
            F.ListedForEscort = false;
        }
    }
    if (F.Kind == 'Pickup') { F.Item = F.Goal; RememberItem(F.Wave,F.Item); }
    else if (F.Carrying) { F.Item = Driver.Objectives.CarriedItem(F.Wave, P); }
    if (F.Kind == 'Dropoff' && F.Carrying && F.Item != None)
    {
        F.NamedCreditPending = !Driver.Objectives.Deposited(F.Wave, F.Item);
    }
    // Observe returns only active bombs absent from the stock DisabledBombs collection.
    if (F.Kind == 'Disable') { F.NamedCreditPending = true; }
    F.Start = P.Location;
    F.FrozenGoal = F.Goal.Location;
    F.PreT = WorldInfo.GameTimeSeconds;
    Nearest = -1.0;
    Down = -1.0;
    foreach WorldInfo.AllPawns(class'SFXPawn_PlayerParty', Ally)
    {
        if (Ally == P || Ally.bDeleteMe || Ally.bIsDead || Ally.Controller == None || Ally.GetTeamNum() != P.GetTeamNum() ||
            !Ally.IsA('SFXPawn_PlayerMP') || (!Ally.Controller.IsA('SFXPlayerControllerMP') && Driver.Squad.Find(Ally) < 0)) continue;
        Dist = VSize(Ally.Location-P.Location);
        if (Ally.bIsDowned && Driver.Rescue.CanSelectTarget(Ally) && (Down < 0.0 || Dist < Down)) { Down = Dist; }
        if (!Ally.bIsDowned && Ally.Health <= 0) continue;
        if (Nearest < 0.0 || Dist < Nearest) { Nearest = Dist; }
        if ((bHuman || Anchor == None || Anchor.bIsDowned || Anchor.bIsDead) && !Ally.bIsDowned && Ally.Health > 0 &&
            (Anchor == None || Anchor.bIsDowned || Anchor.bIsDead || Dist < VSize(Anchor.Location-P.Location))) { Anchor = Ally; }
    }
    if (Down >= 0.0) { Nearest = Down; IsDown = 1; }
    if (Nearest < 0.0 || Anchor == None || Anchor.bDeleteMe || Anchor.bIsDead || Anchor.bIsDowned) return false;
    Shield = P.GetCurrentShields(); MaxShield = P.GetMaxShields();
    if (MaxShield <= 0.0 || Shield < 0.0 || Shield > MaxShield) return false;
    foreach WorldInfo.AllPawns(class'Pawn', Enemy)
    {
        if (Enemy == None || Enemy.bDeleteMe || Enemy.Health <= 0 || Enemy.Controller == None) continue;
        if (F.AI != None && !F.AI.IsHostile(Enemy.Controller)) continue;
        if (bHuman)
        {
            EnemyAI = SFXAI_Core(Enemy.Controller);
            if (EnemyAI == None || !EnemyAI.IsHostile(F.C)) continue;
        }
        Hostiles++;
        if (Enemy.Controller.LineOfSightTo(P)) Visible++;
    }
    if (Hostiles > 0) Exposure = float(Visible)/float(Hostiles);
    F.Values = string(IsDown) $ "," $ FMin(1.0,Nearest/Driver.DistanceScaleUU) $ ",1," $
        FMin(1.0,VSize(F.FrozenGoal-F.Start)/Driver.DistanceScaleUU) $ "," $
        FMin(1.0,VSize(Anchor.Location-P.Location)/Driver.DistanceScaleUU) $ "," $ Exposure $ "," $ Shield/MaxShield $ ",1";
    return true;
}

function Emit(out Frame F, string Outcome, string Metric, float BeforeValue, float AfterValue, float Moved)
{
    local string D;
    local string CommandId;
    local string CommandClass;
    local string Key;
    local string ItemId;
    if (F.Origin == "stock_ai")
    {
        if (F.Command == None || F.AI == None || F.C != F.AI || F.Command.Outer != F.C ||
            !Driver.IsNativeTeacherEligible(F.P)) return;
        CommandId = PathName(F.Command); CommandClass = string(F.Command.Class.Name);
    }
    else
    {
        if (F.Origin != "human_demo" || F.P != ParentTeacher.Host || F.C != F.P.Controller ||
            F.C != Driver.HostController || !F.C.IsLocalPlayerController()) return;
        CommandId = "human_control"; CommandClass = "human_control";
    }
    if (F.P.Controller != F.C || Family(F.Kind) == "" || F.Wave == None || F.Goal == None) return;
    ItemId = "none";
    if (F.Item != None) ItemId = PathName(F.Item);
    Key = PathName(F.Wave) $ "/" $ PathName(F.P) $ "/" $ PathName(F.Goal) $ "/" $ Outcome;
    if (Outcome == "objective_approach") Key $= "/" $ CommandId;
    if (Outcome == "item_delivered") Key $= "/" $ ItemId;
    if (Seen.Find(Key) >= 0 || Written >= 1024 || !OpenWriter()) return;
    Seen.AddItem(Key);
    D = Chr(9);
    Written++;
    Writer.Logf("sg-objective-teacher-v1" $ D $ Session $ D $ Written $ D $ WorldInfo.GetMapName(true) $
        D $ PathName(F.Wave) $ D $ Family(F.Kind) $ D $ F.Origin $ D $ PathName(F.P) $ D $ PathName(F.C) $
        D $ CommandId $ D $ CommandClass $ D $ PathName(F.Goal) $ D $ PathName(F.Goal) $ D $ PathName(F.P) $
        D $ F.PreT $ D $ F.CmdT $ D $ WorldInfo.GameTimeSeconds $ D $ F.Values $ D $ Metric $
        D $ BeforeValue $ D $ AfterValue $ D $ Outcome $ D $ "1" $ D $ ItemId $ D $ Moved);
}

function Actor NativeGoal(SFXAI_Core AI, GameAICommand Cmd)
{
    if (AI == None || Cmd == None || Cmd.Outer != AI) return None;
    if (Cmd.Class.Name == 'SFXAICmd_MoveToGoal') return AI.MoveGoal;
    if (Cmd.Class.Name == 'SFXAICmd_MoveToMeleeRange') return SFXAICmd_MoveToMeleeRange(Cmd).MeleeTarget;
    if (Cmd.Class.Name == 'SFXAICmd_FireWeapon') return AI.FireTarget;
    return None;
}

function bool NativeMovement(GameAICommand Cmd)
{
    return Cmd != None && (Cmd.Class.Name == 'SFXAICmd_MoveToGoal' || Cmd.Class.Name == 'SFXAICmd_MoveToMeleeRange');
}

function bool ConfirmNamedCredit(out Frame F, bool bHuman)
{
    local float Moved;
    if (!F.NamedCreditPending || F.P == None || F.P.bDeleteMe || F.C == None || F.P.Controller != F.C ||
        F.Wave == None || F.Goal == None || Driver == None || Driver.Objectives == None ||
        WorldInfo.GameTimeSeconds <= F.PreT) return false;
    if (!bHuman && (F.AI == None || F.C != F.AI || !Driver.IsNativeTeacherEligible(F.P) ||
        !NativeMovement(F.Command) || F.Command.Outer != F.C || F.CmdT <= F.PreT)) return false;
    Moved = VSize(F.P.Location-F.Start);
    if (F.Kind == 'Dropoff' && F.Carrying && F.Item != None && Driver.Objectives.DeliveredBy(F.Wave,F.Item,F.P))
    {
        Emit(F,"item_delivered","item_deposited_by_actor",0,1,Moved);
        return true;
    }
    if (F.Kind == 'Disable' && Driver.Objectives.DisabledBy(F.Wave,F.Goal,F.P))
    {
        Emit(F,"device_disabled_by_actor","device_disabled_by_actor",0,1,Moved);
        return true;
    }
    return false;
}

function Confirm(out Frame F, bool bHuman)
{
    local SFXPawn Victim;
    local float Moved;
    local float BeforeDist;
    local float AfterDist;
    local bool bMove;
    local Actor CurrentGoal;
    local name CurrentKind;
    local SFXWave CurrentWave;
    local int CurrentCount;
    local bool CurrentCarry;
    local bool EscortListed;
    local bool EscortInside;
    local Frame CarryFrame;
    if (F.P == None || F.P.bDeleteMe || F.P.Controller != F.C || F.Wave == None || F.Goal == None ||
        Driver == None || Driver.Objectives == None || WorldInfo.GameTimeSeconds <= F.PreT) return;
    if (!bHuman && (F.AI == None || !Driver.IsNativeTeacherEligible(F.P))) return;
    Moved = VSize(F.P.Location-F.Start);
    if (bHuman) { F.CmdT = WorldInfo.GameTimeSeconds; ConfirmNamedCredit(F,true); }
    else if (F.Command == None || F.CmdT <= F.PreT) return;
    if (F.Kind == 'Assassination')
    {
        Victim = SFXPawn(F.Goal);
        if (Victim != None && (Victim.bIsDead || Victim.IsInState('Dying')) &&
            Victim.KilledBy == F.C && Victim.ReplicatedDeathInfo.KillerPawn == F.P &&
            (bHuman || F.Command.Class.Name == 'SFXAICmd_FireWeapon'))
        {
            Emit(F, "designated_target_killed", "designated_alive", 1, 0, Moved);
        }
    }
    if (F.Kind == 'Pickup' && !F.Carrying && F.Wave.IsActive &&
        Driver.Objectives.Observe(F.P, CurrentGoal, CurrentKind, CurrentWave, CurrentCount, CurrentCarry) &&
        CurrentWave == F.Wave && CurrentCarry)
    {
        if (F.Item != None && Driver.Objectives.CarriedItem(F.Wave,F.P) == F.Item)
        {
            Emit(F, "item_acquired", "carrying", 0, 1, Moved);
        }
        else
        {
            CarryFrame = F;
            CarryFrame.Item = None;
            Emit(CarryFrame, "actor_began_carrying", "actor_carrying", 0, 1, Moved);
        }
    }
    if (F.Kind == 'Upload' && !F.InZone && Driver.Objectives.InUploadZone(F.Wave,F.P))
    {
        Emit(F,"annex_zone_entered","annex_membership",0,1,Moved);
    }
    if (F.Kind == 'Escort' && F.ListedForEscort && !F.InZone && (bHuman || NativeMovement(F.Command)) &&
        Driver.Objectives.EscortMembership(F.Wave,F.P,F.Goal,EscortListed,EscortInside) && EscortListed && EscortInside)
    {
        Emit(F,"escort_zone_entered","escort_membership",0,1,Moved);
    }
    // Standing inside an upload zone or seeing a deposited-item count cannot
    // attribute a completion to this actor. Never emit an individual award.
    if (bHuman || !F.Wave.IsActive || F.Goal.bDeleteMe || F.AI.GetActiveCommand() != F.Command ||
        NativeGoal(F.AI,F.Command) != F.Goal ||
        !Driver.Objectives.Observe(F.P, CurrentGoal, CurrentKind, CurrentWave, CurrentCount, CurrentCarry) ||
        CurrentGoal != F.Goal || CurrentKind != F.Kind || CurrentWave != F.Wave) return;
    bMove = F.Command.Class.Name == 'SFXAICmd_MoveToGoal' || F.Command.Class.Name == 'SFXAICmd_MoveToMeleeRange';
    BeforeDist = VSize(F.Start-F.FrozenGoal); AfterDist = VSize(F.P.Location-F.FrozenGoal);
    if (bMove && Moved >= 30 && BeforeDist-AfterDist >= 20)
        Emit(F, "objective_approach", "distance_uu", BeforeDist, AfterDist, Moved);
}

function Track(int Slot, SFXPawn P, bool bHuman)
{
    local Frame Empty;
    local Frame F;
    local Frame Prev;
    local GameAICommand Cmd;
    local Actor OtherGoal;
    if (P == None || P.bDeleteMe || P.Controller == None)
    {
        Last[Slot] = Empty;
        if (!bHuman) { Pending[Slot] = Empty; CreditWatch[Slot] = Empty; }
        return;
    }
    Prev = Last[Slot];
    if (bHuman && Prev.P == P && Prev.C == P.Controller && WorldInfo.GameTimeSeconds > Prev.PreT &&
        WorldInfo.GameTimeSeconds <= Prev.PreT+1.25) { Confirm(Prev,true); }
    if (!bHuman && Pending[Slot].P != None)
    {
        if (Pending[Slot].P != P || Pending[Slot].C != P.Controller ||
            WorldInfo.GameTimeSeconds > Pending[Slot].CmdT + 3.0) { Pending[Slot] = Empty; }
        else { Confirm(Pending[Slot],false); }
    }
    if (!bHuman && CreditWatch[Slot].P != None)
    {
        if (CreditWatch[Slot].P != P || CreditWatch[Slot].C != P.Controller || !Driver.IsNativeTeacherEligible(P) ||
            WorldInfo.GameTimeSeconds > CreditWatch[Slot].CmdT + 20.0 || ConfirmNamedCredit(CreditWatch[Slot],false))
        {
            CreditWatch[Slot] = Empty;
        }
        else
        {
            Cmd = CreditWatch[Slot].AI.GetActiveCommand();
            OtherGoal = NativeGoal(CreditWatch[Slot].AI,Cmd);
            if (OtherGoal != None && OtherGoal != CreditWatch[Slot].Goal) { CreditWatch[Slot] = Empty; }
        }
    }
    if (!Capture(P,bHuman,F)) { Last[Slot] = Empty; return; }
    if (!bHuman && CreditWatch[Slot].P != None && (CreditWatch[Slot].Wave != F.Wave || CreditWatch[Slot].Goal != F.Goal))
    {
        CreditWatch[Slot] = Empty;
    }
    if (!bHuman && Prev.P == P && Prev.C == F.C && Prev.Wave == F.Wave && Prev.Goal == F.Goal &&
        WorldInfo.GameTimeSeconds > Prev.PreT && WorldInfo.GameTimeSeconds <= Prev.PreT+1.25)
    {
        Cmd = F.AI.GetActiveCommand();
        if (Cmd != None && Cmd != Prev.Command && NativeGoal(F.AI,Cmd) == Prev.Goal)
        {
            Prev.Command = Cmd; Prev.CmdT = WorldInfo.GameTimeSeconds;
            Prev.Start = P.Location; Prev.FrozenGoal = F.Goal.Location;
            Pending[Slot] = Prev;
            if (Prev.NamedCreditPending && Prev.Kind == F.Kind && Prev.Item == F.Item && NativeMovement(Cmd))
            {
                CreditWatch[Slot] = Prev;
            }
        }
    }
    Last[Slot] = F;
}

function RememberItem(SFXWave Wave, Actor Item)
{
    local int I;
    local ItemWatch Watch;
    if (Wave == None || Item == None || Driver.Objectives.Deposited(Wave,Item)) return;
    for (I=0; I<Items.Length; I++)
    {
        if (Items[I].Wave == Wave && Items[I].Item == Item) return;
    }
    if (Items.Length >= 32) return;
    Watch.Wave = Wave; Watch.Item = Item; Watch.BeforeT = WorldInfo.GameTimeSeconds;
    Items.AddItem(Watch);
}

function CheckDeposits()
{
    local int I;
    local string D;
    local string ItemId;
    local float Now;
    D = Chr(9); Now = WorldInfo.GameTimeSeconds;
    for (I=0; I<Items.Length; I++)
    {
        if (Items[I].Emitted || Items[I].Wave == None || Items[I].Item == None) continue;
        if (!Driver.Objectives.Deposited(Items[I].Wave,Items[I].Item))
        {
            Items[I].BeforeT = Now;
            continue;
        }
        if (Now <= Items[I].BeforeT || Written >= 1024 || !OpenWriter()) return;
        Items[I].Emitted = true; Written++;
        ItemId = PathName(Items[I].Item);
        Writer.Logf("sg-objective-teacher-v1" $ D $ Session $ D $ Written $ D $ WorldInfo.GetMapName(true) $
            D $ PathName(Items[I].Wave) $ D $ "retrieve_deposit" $ D $ "world_only" $ D $ "none" $ D $ "none" $
            D $ "none" $ D $ "none" $ D $ ItemId $ D $ ItemId $ D $ "none" $ D $ Items[I].BeforeT $
            D $ Now $ D $ Now $ D $ "none" $ D $ "stock_item_deposited" $ D $ "0" $ D $ "1" $
            D $ "item_deposited_world" $ D $ "0" $ D $ ItemId $ D $ "0");
    }
}

public final function Sample()
{
    local int I;
    local SFXPawn H;
    local SGIndependentSquadHost NewDriver;
    local Frame Empty;
    if (ParentTeacher == None || ParentTeacher.bDeleteMe || !ParentTeacher.bOpened || Written >= 1024 ||
        WorldInfo.GameTimeSeconds-OpenedAt >= 1800 || !class'SGIndependentSquadSpawner'.static.LocalPrivateHost(Self,H) ||
        H != ParentTeacher.Host) { Destroy(); return; }
    if (ParentTeacher.Team != None) NewDriver = ParentTeacher.Team.Driver;
    if (NewDriver != Driver)
    {
        for (I=0; I<4; I++) { Last[I] = Empty; if (I<3) { Pending[I] = Empty; CreditWatch[I] = Empty; } }
        Driver = NewDriver;
    }
    if (Driver == None || Driver.bDeleteMe || Driver.Squad.Length != 3 || Driver.Objectives == None) return;
    CheckDeposits();
    for (I=0; I<3; I++) Track(I,Driver.Squad[I],false);
    Track(3,H,true);
}

public event function Destroyed()
{
    ClearTimer('Sample');
    if (Writer != None)
    {
        if (bOpen) { Writer.Logf("#closed" $ Chr(9) $ Written $ Chr(9) $ WorldInfo.GameTimeSeconds); Writer.CloseFile(); }
        Writer.Destroy();
    }
    Super.Destroyed();
}

defaultproperties
{
    bHidden=true
    bCollideActors=false
    bBlockActors=false
    RemoteRole=ENetRole.ROLE_None
}
