class SGEnemyDirector extends Actor;

var SGHotBank ModelBank;
var SFXPawn Host;
var SGEnemyAdvanceSlot Slots[3];
var array<SFXPawn> Roster;
var array<SFXWave_Horde> Waves;
var array<SFXPawn> Recent;
var array<float> RetryAt;
var int Cursor;
var int Issued;
var int Decisions;
var int EvidenceRows;
var int ActiveCount;
var string LastResult;
var FileWriter ActionEvidence;
var bool bEvidenceAttempted;

function ReadRoster(SFXGRI GRI)
{
    local SFXWave W;
    local SFXWave_Horde Horde;
    local SFXPawn P;
    local int I;
    Roster.Length = 0;
    Waves.Length = 0;
    foreach GRI.WaveCoordinator.ActiveWaves(W)
    {
        Horde = SFXWave_Horde(W);
        if (Horde == None || !Horde.IsActive || Horde.IsLoading) continue;
        for (I = 0; I < Horde.EnemiesSpawned.Length; I++)
        {
            P = SFXPawn(Horde.EnemiesSpawned[I].Enemy);
            if (P != None && !P.bDeleteMe && Roster.Find(P) < 0)
            {
                Roster.AddItem(P);
                Waves.AddItem(Horde);
            }
        }
    }
    for (I = Recent.Length - 1; I >= 0; I--)
    {
        if (Roster.Find(Recent[I]) < 0)
        {
            Recent.Remove(I, 1);
            RetryAt.Remove(I, 1);
        }
    }
}

function FinishOnline(SGEnemyAdvanceSlot S, string Result)
{
    local string PolicyId;
    if (S.OnlineId <= 0 || ModelBank == None || !S.StillOwned()) return;
    PolicyId = S.ModelDigest;
    if (S.WireAdler == "baked") PolicyId = "compiled-default";
    ModelBank.RecordOnline(S.OnlineId, S.Soldier, "enemy", S.OnlineInputs, 1, PolicyId, Result);
    S.OnlineId = 0;
}

function RecordObservedAdvance(SGEnemyAdvanceSlot S, float Moved, float Progress)
{
    local string T;
    local SFXPawn CurrentHost;
    if (S == None || S.Observed || !S.StillOwned() || S.Target != Host || Moved < 24.0 || Progress < 24.0 ||
        !class'SGIndependentSquadSpawner'.static.LocalPrivateHost(Self, CurrentHost) || CurrentHost != Host ||
        ModelBank == None || ModelBank.bDeleteMe) return;
    FinishOnline(S, "progress");
    T = Chr(9);
    if (ActionEvidence == None && !bEvidenceAttempted)
    {
        bEvidenceAttempted = true;
        ActionEvidence = Spawn(class'FileWriter', Self);
        if (ActionEvidence != None)
        {
            if (!ActionEvidence.OpenFile("SGEnemyActionEvidence", 0, "tsv", true, false))
            {
                ActionEvidence.Destroy();
                ActionEvidence = None;
            }
            else
            {
                ActionEvidence.Logf("schema" $ T $ "world" $ T $ "map" $ T $ "side" $ T $ "action" $ T $
                    "generation" $ T $ "modelDigest" $ T $ "wireAdler" $ T $ "issueCount" $ T $ "issueGameTime" $ T $
                    "sampleGameTime" $ T $ "pawn" $ T $ "controller" $ T $ "target" $ T $ "command" $ T $
                    "confidence" $ T $ "issuePosition" $ T $ "samplePosition" $ T $ "issueGoal" $ T $
                    "displacementUU" $ T $ "progressToOriginalGoalUU" $ T $ "commandActiveAtSample" $ T $
                    "hordeWave" $ T $ "stockEnemyType" $ T $ "stockArchetype" $ T $ "pawnClass" $ T $
                    "controllerClass" $ T $ "precedingCommand" $ T $ "operation" $ T $ "protectedTarget");
            }
        }
    }
    if (ActionEvidence == None || !ModelBank.ReserveEvidenceRow()) return;
    ActionEvidence.Logf("sg-enemy-action-v2" $ T $ PathName(WorldInfo) $ T $ GetURLMap() $ T $ "enemy" $ T $
        "transformer_advance" $ T $ S.Generation $ T $ S.ModelDigest $ T $ S.WireAdler $ T $ S.Serial $ T $
        S.IssuedAt $ T $ WorldInfo.GameTimeSeconds $ T $ PathName(S.Soldier) $ T $ PathName(S.AI) $ T $
        PathName(Host) $ T $ PathName(S.OwnedMove) $ T $ S.Confidence $ T $ S.StartPosition $ T $
        S.Soldier.Location $ T $ S.StartGoal $ T $ Moved $ T $ Progress $ T $ true $ T $ PathName(S.Wave) $ T $
        S.Wave.EnemyList[S.TypeIndex].EnemyType $ T $ S.Wave.EnemyList[S.TypeIndex].EnemyArchetypeName $ T $
        PathName(S.Soldier.Class) $ T $ PathName(S.AI.Class) $ T $ S.InitialCommand $ T $
        PathName(S.Operation) $ T $ PathName(S.ProtectedTarget));
    S.Observed = true;
    EvidenceRows++;
}

function SampleSlots(float Now)
{
    local SGEnemyAdvanceSlot S;
    local float Moved;
    local float Progress;
    local float Delta;
    local int I;
    ActiveCount = 0;
    for (I = 0; I < 3; I++)
    {
        S = Slots[I];
        if (S == None || S.OwnedMove == None) continue;
        if (!S.StillOwned()) { S.Release(); continue; }
        Delta = Now - S.IssuedAt;
        if (!S.Observed && Delta > 0.0 && Now <= S.Deadline)
        {
            Moved = VSize(S.Soldier.Location - S.StartPosition);
            Progress = VSize(S.StartPosition - S.StartGoal) - VSize(S.Soldier.Location - S.StartGoal);
            if (Moved >= 24.0 && Progress >= 24.0 && Moved <= 32.0 + 2.5 * S.Soldier.GroundSpeed * Delta)
            {
                RecordObservedAdvance(S, Moved, Progress);
            }
        }
        if (Now >= S.Deadline)
        {
            if (S.OnlineId > 0 && Now <= S.Deadline + 0.75 &&
                VSize(S.Soldier.Location - S.StartPosition) < 12.0 &&
                VSize(Host.Location - S.StartGoal) < 12.0 &&
                VSize(S.Soldier.Location - Host.Location) > 220.0)
                FinishOnline(S, "failed");
            S.Release();
        }
        else { ActiveCount++; }
    }
}

function Consider(float Now)
{
    local SGEnemyAdvanceSlot Free;
    local SFXPawn P;
    local SFXAI_Core AI;
    local SGHotCheckpoint Profile;
    local SFXWave_Horde W;
    local int I;
    local SFXWave_Operation Operation;
    local Actor Protected;
    local int Count;
    local int Previous;
    local int Idx;
    local int TypeIndex;
    local float HP;
    local float MaxHP;
    local float DistanceUU;
    local float Score;
    local bool bSeen;
    local bool bCovered;
    if (ModelBank == None || ModelBank.bDeleteMe || Roster.Length == 0) return;
    for (I = 0; I < 3; I++)
    {
        if (Slots[I] != None && Slots[I].OwnedMove == None) { Free = Slots[I]; break; }
    }
    if (Free == None) return;
    // Advance the cursor even for a native-policy decision or an unavailable special unit.
    for (Count = 0; Count < Roster.Length; Count++)
    {
        if (Cursor >= Roster.Length) Cursor = 0;
        Idx = Cursor;
        Cursor++;
        P = Roster[Idx];
        Previous = Recent.Find(P);
        if (Previous >= 0 && Now < RetryAt[Previous]) continue;
        AI = SFXAI_Core(P.Controller);
        W = Waves[Idx];
        TypeIndex = class'SGEnemyAdvanceSlot'.static.RosterType(W, P);
        if (TypeIndex < 0 || !class'SGEnemyAdvanceSlot'.static.CombatScope(SFXGRI(WorldInfo.GRI), P, Operation, Protected) ||
            !class'SGEnemyAdvanceSlot'.static.MobileHostile(P, AI, Host) ||
            !class'SGEnemyAdvanceSlot'.static.CanStart(AI)) continue;
        DistanceUU = VSize(P.Location - Host.Location);
        HP = P.GetCurrentHealth();
        MaxHP = P.GetMaxHealth();
        if (DistanceUU <= 180.0 || DistanceUU > 3000.0 || HP <= 0.0 || MaxHP < HP) continue;
        if (Previous < 0) { Recent.AddItem(P); RetryAt.AddItem(Now + 8.0); }
        else { RetryAt[Previous] = Now + 8.0; }
        Decisions++;
        Profile = ModelBank.Active;
        bSeen = AI.LineOfSightTo(Host);
        bCovered = P.IsInCover();
        if (class'SGME3EnemyPolicy'.static.ShouldAdvance(DistanceUU, bSeen, HP / MaxHP, bCovered, Score, Profile))
        {
            if (Free.Issue(W, TypeIndex, P, AI, Host, ModelBank, Score, Issued + 1))
            {
                Free.OnlineInputs = (DistanceUU / 3000.0) $ "," $ int(bSeen) $ "," $ (HP / MaxHP) $ "," $ int(bCovered);
                Free.OnlineId = ModelBank.NextOnlineDecision();
                Issued++;
                ActiveCount++;
                LastResult = "advance " $ W.EnemyList[TypeIndex].EnemyType $ " " $ PathName(P);
            }
        }
        else { LastResult = "native " $ W.EnemyList[TypeIndex].EnemyType; }
        return;
    }
}

function ReleaseAll()
{
    local int I;
    for (I = 0; I < 3; I++) if (Slots[I] != None) Slots[I].Release();
    ActiveCount = 0;
}

function Step()
{
    local SFXPawn CurrentHost;
    local SFXGRI GRI;
    local SFXWave_Operation Operation;
    local Actor Protected;
    if (!class'SGIndependentSquadSpawner'.static.LocalPrivateHost(Self, CurrentHost) || CurrentHost != Host)
    {
        Destroy();
        return;
    }
    GRI = SFXGRI(WorldInfo.GRI);
    if (!class'SGEnemyAdvanceSlot'.static.CombatScope(GRI, None, Operation, Protected) || Host.bIsDowned || Host.bIsDead || Host.Health <= 0)
    {
        ReleaseAll();
        LastResult = "native outside eligible private horde";
        return;
    }
    SampleSlots(WorldInfo.GameTimeSeconds);
    ReadRoster(GRI);
    Consider(WorldInfo.GameTimeSeconds);
}

function Begin(SFXPawn TargetHost)
{
    local int I;
    if (TargetHost == None || Host != None) return;
    Host = TargetHost;
    ModelBank = class'SGHotBankAccess'.static.FindOrCreate(Self);
    for (I = 0; I < 3; I++) Slots[I] = new class'SGEnemyAdvanceSlot';
    LastResult = "enabled";
    SetTimer(0.5, true, 'Step');
    Report();
}

function Report()
{
    local PlayerController PC;
    if (Host == None) return;
    PC = PlayerController(Host.Controller);
    if (PC != None) PC.ClientMessage("SG enemy | wave roster=" $ Roster.Length $ " | active=" $ ActiveCount $
        "/3 | decisions=" $ Decisions $ " | orders=" $ Issued $ " | observed=" $ EvidenceRows $ " | last=" $ LastResult);
}

public event function Destroyed()
{
    ClearTimer('Step');
    ReleaseAll();
    if (ActionEvidence != None)
    {
        ActionEvidence.CloseFile();
        ActionEvidence.Destroy();
        ActionEvidence = None;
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
