class SGEnemyDirector extends Actor;

var SFXPawn Host;
var SFXPawn Soldier;
var SFXAI_Core AI;
var SFXAICmd_MoveToGoal OwnedMove;
var float Deadline;
var float NextDecision;
var vector StartPosition;
var vector StartGoal;
var int Issued;
var int Decisions;
var float Confidence;
var float Displacement;
var float Approach;
var string LastResult;

function bool IsNormalTrooper(SFXPawn P, SFXAI_Core Brain)
{
    local Object Template;
    local int Depth;
    if (P == None || Brain == None || P.Class.Name != 'SFXPawn_Trooper' ||
        Brain.Class.Name != 'SFXAI_Trooper' || P.Controller != Brain || Brain.MyBP != P ||
        P.bDeleteMe || P.bIsDowned || P.Health <= 0 || Brain.bDying ||
        Brain.ObjectiveGoalActor != None || Host == None || Host.Controller == None ||
        !Brain.IsHostile(Host.Controller) || Host.GetTeamNum() == P.GetTeamNum())
    {
        return false;
    }
    Template = P.ObjectArchetype;
    for (Depth = 0; Template != None && Depth < 8; Depth++)
    {
        if (PathName(Template) ~= "Char_Enemies.Archetypes.Cerberus.AssaultTrooper") return true;
        if (Template.ObjectArchetype == Template) break;
        Template = Template.ObjectArchetype;
    }
    return false;
}

function ReleaseOwnedMove()
{
    if (OwnedMove != None)
    {
        if (Soldier != None && !Soldier.bDeleteMe)
        {
            Displacement = VSize(Soldier.Location - StartPosition);
            Approach = VSize(StartPosition - StartGoal) - VSize(Soldier.Location - StartGoal);
        }
        if (AI != None && !AI.bDeleteMe)
        {
            // Exact command instance only, including a temporarily paused command.
            AI.AbortCommand(OwnedMove);
        }
        OwnedMove = None;
    }
}

function Report()
{
    local PlayerController PC;
    if (Host == None) return;
    PC = PlayerController(Host.Controller);
    if (PC != None)
    {
        PC.ClientMessage("SG enemy | soldier=" $ PathName(Soldier) $ " | decisions=" $ Decisions
            $ " | orders=" $ Issued $ " | last=" $ LastResult $ " | confidence=" $ Confidence
            $ " | displacement UU=" $ Displacement $ " | approach UU=" $ Approach);
    }
}

function bool BindSoldier()
{
    local SFXPawn P;
    local SFXAI_Core Brain;
    local float Dist;
    local float Nearest;
    if (IsNormalTrooper(Soldier, AI)) return true;
    Soldier = None;
    AI = None;
    Nearest = 3000.0;
    foreach WorldInfo.AllPawns(class'SFXPawn', P)
    {
        Brain = SFXAI_Core(P.Controller);
        if (IsNormalTrooper(P, Brain))
        {
            Dist = VSize(P.Location - Host.Location);
            if (Dist < Nearest)
            {
                Soldier = P;
                AI = Brain;
                Nearest = Dist;
            }
        }
    }
    return Soldier != None;
}

function Step()
{
    local SFXPawn CurrentHost;
    local SFXGRI GRI;
    local float Now;
    local float DistanceUU;
    local float HitPoints;
    local float MaxHP;
    local SFXAICmd_MoveToGoal Cmd;
    if (!class'SGIndependentSquadSpawner'.static.LocalPrivateHost(Self, CurrentHost) || CurrentHost != Host)
    {
        Destroy();
        return;
    }
    GRI = SFXGRI(WorldInfo.GRI);
    if (!class'SGNativeTeacherGuard'.static.HordeOnly(GRI) ||
        Host.bDeleteMe || Host.Health <= 0 || Host.bIsDowned)
    {
        ReleaseOwnedMove();
        LastResult = "native outside eligible combat";
        return;
    }
    Now = WorldInfo.GameTimeSeconds;
    if (OwnedMove != None)
    {
        if (Now >= Deadline || !IsNormalTrooper(Soldier, AI))
        {
            ReleaseOwnedMove();
            LastResult = "bounded advance ended";
            Report();
        }
        return;
    }
    if (Now < NextDecision) return;
    NextDecision = Now + 2.0;
    if (!BindSoldier())
    {
        LastResult = "waiting for ordinary Cerberus Assault Trooper";
        return;
    }
    DistanceUU = VSize(Soldier.Location - Host.Location);
    HitPoints = Soldier.GetCurrentHealth();
    MaxHP = Soldier.GetMaxHealth();
    if (DistanceUU <= 180.0 || DistanceUU > 3000.0 || HitPoints <= 0 || MaxHP < HitPoints)
    {
        LastResult = "native outside model range";
        return;
    }
    Decisions++;
    if (!class'SGME3EnemyPolicy'.static.ShouldAdvance(DistanceUU, AI.LineOfSightTo(Host),
            HitPoints / MaxHP, Soldier.IsInCover(), Confidence))
    {
        LastResult = "native model decision";
        return;
    }
    // Same initialization as stock MoveToGoal, retaining this exact instance
    // for time-bounded release. Do not replace a stock movement request.
    if (AI.FindCommandOfClass(class'SFXAICmd_MoveToGoal') != None || AI.MoveGoal != None)
    {
        LastResult = "native movement already active";
        return;
    }
    // Taint the exact source pawn before any custom movement, even if logging starts later.
    if (!class'SGNativeTeacherGuard'.static.Mark(Soldier)) return;
    Cmd = new (AI) class'SFXAICmd_MoveToGoal';
    if (Cmd == None) return;
    AI.MoveGoal = Host;
    AI.MoveOffset = 180.0;
    Cmd.m_bAllowedToFire = true;
    Cmd.m_bUsePartialPaths = true;
    Cmd.m_bRotateBeforeMoving = false;
    Cmd.m_bMovingToFireTarget = AI.FireTarget == Host;
    StartPosition = Soldier.Location;
    StartGoal = Host.Location;
    AI.PushCommand(Cmd);
    if (AI.FindCommandOfClass(class'SFXAICmd_MoveToGoal') != Cmd)
    {
        AI.AbortCommand(Cmd);
        if (AI.MoveGoal == Host) { AI.MoveGoal = None; AI.MoveOffset = 0.0; }
        LastResult = "native command was not accepted";
        return;
    }
    OwnedMove = Cmd;
    Issued++;
    Deadline = Now + 2.0;
    NextDecision = Now + 8.0;
    LastResult = "model advance submitted";
    Report();
}

function Begin(SFXPawn TargetHost)
{
    Host = TargetHost;
    LastResult = "enabled";
    SetTimer(0.5, true, 'Step');
    Report();
}

public event function Destroyed()
{
    ClearTimer('Step');
    ReleaseOwnedMove();
    Super.Destroyed();
}

defaultproperties
{
    bHidden=true
    bCollideActors=false
    bBlockActors=false
    RemoteRole=ENetRole.ROLE_None
}
