class SGHotPolicyControl extends Actor;

var PlayerController HostPC;
var SFXOnlineHTTPRequest InFlight;
var SFXOnlineComponentHTTPManager Manager;
var bool bTimedOut;
var SGHotBank Bank;
var int WorldToken;
var int AppliedRevision;
var int StagingGeneration;
var string StagingAllyDigest;
var string StagingEnemyDigest;
var array<float> StagingAlly;
var array<float> StagingEnemy;
var int AllySumA;
var int AllySumB;
var int EnemySumA;
var int EnemySumB;
var bool bStateRequest;
var bool bEnemyPage;
var float SentAt;
var float NextPoll;
var float NextState;
var int ConsecutiveFailures;

public final function bool InPrivateMap()
{
    local SFXGRI GRI;
    local SFXTelemetryGameSession Session;
    if (bDeleteMe || WorldInfo == None || int(Role) != 3 || WorldInfo.bIsLobbyLevel ||
        WorldInfo.Game == None || !WorldInfo.Game.IsA('SFXGameInfoMP') ||
        WorldInfo.Game.IsA('SFXGameInfoMP_Lobby') || HostPC == None || HostPC.bDeleteMe ||
        HostPC.WorldInfo != WorldInfo || !HostPC.IsLocalPlayerController() ||
        WorldInfo.GetALocalPlayerController() != HostPC) return false;
    GRI = SFXGRI(WorldInfo.GRI);
    Session = class'SFXTelemetry'.static.GetInstanceGameSession();
    return GRI != None && GRI.bMultiplayer && !GRI.IsGameOver() && Session != None && Session.bPrivateGame;
}

public final function bool Begin(PlayerController PC)
{
    if (HostPC != None || PC == None) return false;
    HostPC = PC;
    if (!InPrivateMap()) { HostPC = None; return false; }
    Bank = class'SGHotBankAccess'.static.FindOrCreate(Self);
    if (Bank == None) { HostPC = None; return false; }
    WorldToken = 1 + Rand(1000000000);
    SetTimer(0.25, true, 'Poll');
    Poll();
    return true;
}

private final function ClearStaging()
{
    StagingGeneration = 0;
    StagingAllyDigest = "";
    StagingEnemyDigest = "";
    StagingAlly.Length = 0;
    StagingEnemy.Length = 0;
    AllySumA = 1;
    AllySumB = 0;
    EnemySumA = 1;
    EnemySumB = 0;
}

private final function Failed()
{
    ClearStaging();
    ConsecutiveFailures = Min(5, ConsecutiveFailures + 1);
    NextPoll = WorldInfo.RealTimeSeconds + float(1 << ConsecutiveFailures);
    NextState = 0.0;
}

private final function bool UInt(string Text, out int Value)
{
    local int I;
    local int Digit;
    Value = 0;
    if (Len(Text) == 0 || Len(Text) > 10 || (Len(Text) > 1 && Left(Text, 1) == "0")) return false;
    for (I = 0; I < Len(Text); I++)
    {
        Digit = Asc(Mid(Text, I, 1)) - 48;
        if (Digit < 0 || Digit > 9 || Value > 214748364 || (Value == 214748364 && Digit > 7)) return false;
        Value = Value * 10 + Digit;
    }
    return true;
}

private final function bool Flag(string Text)
{
    return Text == "0" || Text == "1";
}

private final function bool Digest(string Text)
{
    local int I;
    local int C;
    if (Len(Text) != 64) return false;
    for (I = 0; I < 64; I++)
    {
        C = Asc(Mid(Text, I, 1));
        if (!(C >= 48 && C <= 57) && !(C >= 97 && C <= 102)) return false;
    }
    return true;
}

private final function bool Decimal(string Text, out float Value)
{
    local int I;
    local int C;
    local int Whole;
    local int Fraction;
    local int WholeValue;
    local bool HasFraction;
    local bool NonzeroFraction;
    local int Start;
    if (Len(Text) == 0 || Len(Text) > 14) return false;
    if (Left(Text, 1) == "-") Start = 1;
    for (I = Start; I < Len(Text); I++)
    {
        C = Asc(Mid(Text, I, 1));
        if (C == 46 && !HasFraction && Whole > 0) { HasFraction = true; }
        else if (C >= 48 && C <= 57)
        {
            if (HasFraction) { Fraction++; if (C != 48) NonzeroFraction = true; }
            else { Whole++; WholeValue = WholeValue * 10 + C - 48; }
        }
        else { return false; }
        if (Whole > 3 || Fraction > 9) return false;
    }
    if (Whole == 0 || (HasFraction && Fraction == 0) || WholeValue > 256 ||
        (WholeValue == 256 && NonzeroFraction)) return false;
    Value = float(Text);
    return Value >= -256.0 && Value <= 256.0;
}

private final function bool SplitFields(string Text, string Separator, int Limit, out array<string> Parts)
{
    local int Pos;
    local string Piece;
    Parts.Length = 0;
    while (Parts.Length < Limit)
    {
        Pos = InStr(Text, Separator);
        if (Pos < 0)
        {
            if (Len(Text) == 0) return false;
            Parts.AddItem(Text);
            return true;
        }
        if (Pos == 0) return false;
        Piece = Left(Text, Pos);
        Parts.AddItem(Piece);
        Text = Mid(Text, Pos + 1);
    }
    return false;
}

// The holder of the original model file computes this per role independently.
private final function Accumulate(string Text, out int SumA, out int SumB)
{
    local int I;
    for (I = 0; I < Len(Text); I++)
    {
        SumA += Asc(Mid(Text, I, 1));
        if (SumA >= 65521) SumA -= 65521;
        SumB += SumA;
        if (SumB >= 65521) SumB -= 65521;
    }
}

private final function string HexFour(int Value)
{
    local string Digits;
    local string Result;
    local int I;
    Digits = "0123456789abcdef";
    for (I = 0; I < 4; I++)
    {
        Result = Mid(Digits, Value & 15, 1) $ Result;
        Value = Value >> 4;
    }
    return Result;
}

private final function string StateURL()
{
    local int Bits;
    local int Revision;
    local string Ally;
    local string Enemy;
    local string AllyWire;
    local string EnemyWire;
    Bits = class'SGHotSquadMode'.static.ReadModeBits(HostPC);
    if (Bits < 0 || AppliedRevision == 0) { Bits = 0; Revision = 0; }
    else { Revision = AppliedRevision; }
    Ally = "-";
    Enemy = "-";
    AllyWire = "-";
    EnemyWire = "-";
    if (Bank.Active != None)
    {
        Ally = Bank.Active.AllyDigest;
        Enemy = Bank.Active.EnemyDigest;
        AllyWire = Bank.Active.AllyWireAdler;
        EnemyWire = Bank.Active.EnemyWireAdler;
    }
    return "http://127.0.0.1:18199/me3/v4/state?r=" $ string(Revision) $ "&g=" $ string(Bank.ActiveGeneration) $
        "&s=" $ string(Bits) $ "&a=" $ Ally $ "&e=" $ Enemy $ "&w=" $ string(WorldToken) $
        "&x=" $ AllyWire $ "&y=" $ EnemyWire;
}

private final function bool Send(string URL)
{
    local SFXOnlineSubsystem Subsystem;
    Subsystem = class'SFXOnlineSubsystem'.static.GetOnlineSubsystem();
    if (Subsystem == None) return false;
    Manager = Subsystem.GetComponentHTTPManager();
    if (Manager == None || !Manager.mServiceStarted) return false;
    // Yield to stock traffic. The game calls this same API in HTTPRequestJob.DoExecute.
    if (Manager.mRequests.Length != 0 || int(Manager.mState) != 0)
    {
        NextPoll = WorldInfo.RealTimeSeconds + 0.5;
        return true;
    }
    InFlight = new class'SFXOnlineHTTPRequest';
    if (InFlight == None) return false;
    InFlight.Reset();
    InFlight.SetBaseURL(URL);
    InFlight.FillDefaultParameters();
    bTimedOut = false;
    SentAt = WorldInfo.RealTimeSeconds;
    Manager.QueueRequest(InFlight);
    return true;
}

private final function WaitForRequest(float Now)
{
    if (InFlight.mComplete) { Received(InFlight); return; }
    if (Now - SentAt <= 24.0) return;
    if (!bTimedOut) { bTimedOut = true; Failed(); }
    // Never alter the game's shared queue. Recover when it releases this exact request,
    // even if its completion bit was lost, without accumulating unanswered requests.
    if (Manager == None || (Manager.mRequests.Find(InFlight) < 0 &&
        (Manager.mCurrentRequest != InFlight || int(Manager.mState) == 0))) InFlight = None;
}

public final function Poll()
{
    local string URL;
    local float Now;
    if (!InPrivateMap()) { Destroy(); return; }
    if (Bank == None || Bank.bDeleteMe) return;
    Now = WorldInfo.RealTimeSeconds;
    if (InFlight != None) { WaitForRequest(Now); return; }
    if (Now < NextPoll) return;
    bStateRequest = Now >= NextState || (StagingGeneration > 0 && StagingAlly.Length == 979 && StagingEnemy.Length == 155);
    if (bStateRequest) { URL = StateURL(); }
    else if (StagingGeneration > 0)
    {
        bEnemyPage = StagingAlly.Length == 979;
        if (bEnemyPage) { URL = "E/" $ string(StagingEnemy.Length); }
        else { URL = "A/" $ string(StagingAlly.Length); }
        URL = "http://127.0.0.1:18199/me3/v4/weights/" $ string(StagingGeneration) $ "/" $ URL;
    }
    else { return; }
    if (!Send(URL)) Failed();
}

private final function bool State(string Body)
{
    local array<string> F;
    local int Revision;
    local int Generation;
    local bool Success;
    if (!SplitFields(Body, "|", 9, F) || F.Length != 9 || F[0] != "S4" ||
        !UInt(F[1], Revision) || !Flag(F[2]) || !Flag(F[3]) || !Flag(F[4]) || !UInt(F[5], Generation)) return false;
    if (F[6] == "P")
    {
        if (Generation == 0 || !Digest(F[7]) || !Digest(F[8])) return false;
    }
    else if ((F[6] == "N" && Generation == 0) || (F[6] == "B" && Generation > 0))
    {
        if (F[7] != "-" || F[8] != "-") return false;
    }
    else return false;
    if (Revision > AppliedRevision &&
        class'SGHotSquadMode'.static.Apply(HostPC, Revision, F[2] == "1", F[3] == "1", F[4] == "1"))
    {
        AppliedRevision = Revision;
    }
    NextState = WorldInfo.RealTimeSeconds + 2.0;
    if (F[6] == "N" || Generation <= Bank.ActiveGeneration) { ClearStaging(); return true; }
    if (F[6] == "B") { ClearStaging(); return Bank.ResetToBaked(Generation); }
    if (Generation != StagingGeneration || F[7] != StagingAllyDigest || F[8] != StagingEnemyDigest)
    {
        ClearStaging();
        StagingGeneration = Generation;
        StagingAllyDigest = F[7];
        StagingEnemyDigest = F[8];
        return true;
    }
    if (StagingAlly.Length == 979 && StagingEnemy.Length == 155)
    {
        Success = Bank.InstallProfile(Generation, StagingAllyDigest, StagingEnemyDigest, StagingAlly, StagingEnemy);
        if (Success && Bank.Active != None)
        {
            Bank.Active.AllyWireAdler = HexFour(AllySumB) $ HexFour(AllySumA);
            Bank.Active.EnemyWireAdler = HexFour(EnemySumB) $ HexFour(EnemySumA);
        }
        ClearStaging();
        NextState = 0.0;
        return Success;
    }
    return true;
}

private final function bool Page(string Body)
{
    local array<string> F;
    local array<string> Numbers;
    local array<float> Parsed;
    local int Gen;
    local int Offset;
    local int Remain;
    local int I;
    local float Value;
    if (!SplitFields(Body, "|", 6, F) || F.Length != 6 || F[0] != "W4" || !UInt(F[1], Gen) ||
        Gen != StagingGeneration || !UInt(F[3], Offset)) return false;
    if (bEnemyPage)
    {
        if (F[2] != "E" || F[4] != StagingEnemyDigest || Offset != StagingEnemy.Length) return false;
        Remain = 155 - Offset;
    }
    else
    {
        if (F[2] != "A" || F[4] != StagingAllyDigest || Offset != StagingAlly.Length) return false;
        Remain = 979 - Offset;
    }
    if (!SplitFields(F[5], ",", 32, Numbers) || Numbers.Length != Min(32, Remain)) return false;
    for (I = 0; I < Numbers.Length; I++)
    {
        if (!Decimal(Numbers[I], Value)) return false;
        Parsed.AddItem(Value);
    }
    if (Offset > 0) F[5] = "," $ F[5];
    if (bEnemyPage) { Accumulate(F[5], EnemySumA, EnemySumB); }
    else { Accumulate(F[5], AllySumA, AllySumB); }
    for (I = 0; I < Parsed.Length; I++)
    {
        if (bEnemyPage) { StagingEnemy.AddItem(Parsed[I]); }
        else { StagingAlly.AddItem(Parsed[I]); }
    }
    return true;
}

public final function Received(SFXOnlineHTTPRequest Request)
{
    local bool Success;
    if (InFlight == None || Request == None || InFlight != Request) return;
    InFlight = None;
    if (!InPrivateMap() || Bank == None || Bank.bDeleteMe || bTimedOut) return;
    if (WorldInfo.RealTimeSeconds - SentAt <= 24.0 && Request.mResultSuccess && Request.mResultResponseCode == 200 &&
        Request.mResultSize <= 768 && Len(Request.mResultBody) > 0 && Len(Request.mResultBody) <= 768)
    {
        if (bStateRequest) { Success = State(Request.mResultBody); }
        else { Success = Page(Request.mResultBody); }
    }
    if (!Success) { Failed(); }
    else { ConsecutiveFailures = 0; NextPoll = 0.0; }
}

public event function Destroyed()
{
    ClearTimer('Poll');
    InFlight = None;
    ClearStaging();
    Super.Destroyed();
}

defaultproperties
{
    bHidden=true
    bCollideActors=false
    bBlockActors=false
    RemoteRole=ENetRole.ROLE_None
}
