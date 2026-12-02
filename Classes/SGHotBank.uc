class SGHotBank extends Actor;

var privatewrite SGHotCheckpoint Active;
var privatewrite int ActiveGeneration;
var privatewrite int EvidenceRows;
var FileWriter OnlineWriter;
var string OnlineEpisode;
var privatewrite string TeacherWorld;

var int OnlineSequence;
var int OnlineCount;
var bool bOnlineOpenFailed;

public final function string TeacherSessionPrefix(string FirstFilename)
{
    if (WorldInfo == None || int(Role) != 3 || Len(FirstFilename) == 0) return "";
    if (TeacherWorld == "")
        TeacherWorld = TimeStamp() $ "/" $ PathName(WorldInfo) $ "/" $ FirstFilename;
    return "SGWORLD1=" $ TeacherWorld $ "|";
}

public final function int NextOnlineDecision()
{
    OnlineSequence++;
    return OnlineSequence;
}

// All emitters use this world's shared bank. A reset of either director cannot
// split an episode or reuse a decision id. One TSV is closed on world teardown.
public final function RecordOnline(int Decision, SFXPawn Member, string Side, string Inputs,
                                   int Action, string PolicyId, string Result)
{
    local string Sep;
    local SFXTelemetryGameSession Session;
    local SFXGRI G;
    if (int(Role) != 3 || Decision <= 0 || Member == None || Member.WorldInfo != WorldInfo ||
        Member.bDeleteMe || WorldInfo == None || WorldInfo.bIsLobbyLevel || Len(Inputs) == 0 ||
        OnlineCount >= 4096 || bOnlineOpenFailed) return;
    G = SFXGRI(WorldInfo.GRI);
    Session = class'SFXTelemetry'.static.GetInstanceGameSession();
    if (Session == None || !Session.bPrivateGame || G == None || !G.bMultiplayer ||
        G.IsGameOver() || G.WaveCoordinator == None || WorldInfo.GetALocalPlayerController() == None) return;
    Sep = Chr(9);
    if (OnlineWriter == None)
    {
        OnlineWriter = Spawn(class'FileWriter', Self);
        if (OnlineWriter == None || !OnlineWriter.OpenFile("SGOnlineOutcomes", 0, "tsv", true, false))
        {
            bOnlineOpenFailed = true;
            if (OnlineWriter != None) { OnlineWriter.Destroy(); OnlineWriter = None; }
            return;
        }
        OnlineEpisode = TimeStamp() $ "-" $ PathName(WorldInfo) $ "-" $ OnlineWriter.Filename;
        OnlineWriter.Logf("schema" $ Sep $ "episode" $ Sep $ "decision" $ Sep $ "actor" $ Sep $
            "role" $ Sep $ "features" $ Sep $ "action" $ Sep $ "policy" $ Sep $ "outcome");
    }
    OnlineWriter.Logf("sg-online-outcome-v1" $ Sep $ OnlineEpisode $ Sep $ Decision $ Sep $
        PathName(Member) $ Sep $ Side $ Sep $ Inputs $ Sep $ Action $ Sep $ PolicyId $ Sep $ Result);
    OnlineCount++;
}

public event function Destroyed()
{
    if (OnlineWriter != None)
    {
        OnlineWriter.Logf("#closed" $ Chr(9) $ OnlineCount);
        OnlineWriter.CloseFile();
        OnlineWriter.Destroy();
        OnlineWriter = None;
    }
    Super.Destroyed();
}

public final function bool ReserveEvidenceRow()
{
    if (int(Role) != 3 || EvidenceRows >= 200) { return false; }
    EvidenceRows++;
    return true;
}

static final function bool DigestValid(string Digest)
{
    local int I;
    if (Len(Digest) != 64) return false;
    for (I = 0; I < 64; I++)
    {
        if (InStr("0123456789abcdef", Mid(Digest, I, 1), false, false) < 0) return false;
    }
    return true;
}

static final function bool ValuesValid(out array<float> Values, int Count)
{
    local int I;
    if (Values.Length != Count) return false;
    for (I = 0; I < Count; I++)
    {
        if (!(Values[I] >= -256.0 && Values[I] <= 256.0)) return false;
    }
    return true;
}

static final function CopyRows(out array<float> Values, int Offset, int Count, out array<float> Rows)
{
    local int I;
    Rows.Length = Count;
    for (I = 0; I < Count; I++) Rows[I] = Values[Offset + I];
}

public final function bool InstallProfile(int Generation, string AllyDigest, string EnemyDigest,
                                         array<float> AllyFlat, array<float> EnemyFlat)
{
    local SGHotCheckpoint Candidate;
    if (int(Role) != 3 || Generation <= ActiveGeneration || !DigestValid(AllyDigest) ||
        !DigestValid(EnemyDigest) || !ValuesValid(AllyFlat, 979) || !ValuesValid(EnemyFlat, 155))
    {
        return false;
    }
    Candidate = new(Self) class'SGHotCheckpoint';
    if (Candidate == None) return false;
    Candidate.AllyDigest = AllyDigest;
    Candidate.EnemyDigest = EnemyDigest;
    CopyRows(AllyFlat, 0, 14, Candidate.ScoreRows);
    CopyRows(AllyFlat, 14, 672, Candidate.ValueRows);
    CopyRows(AllyFlat, 686, 48, Candidate.ResidualBias);
    CopyRows(AllyFlat, 734, 240, Candidate.HeadWeight);
    CopyRows(AllyFlat, 974, 5, Candidate.HeadBias);
    CopyRows(EnemyFlat, 0, 9, Candidate.AttentionScore);
    CopyRows(EnemyFlat, 9, 108, Candidate.HiddenRows);
    CopyRows(EnemyFlat, 117, 12, Candidate.HiddenBias);
    CopyRows(EnemyFlat, 129, 24, Candidate.Classifier);
    CopyRows(EnemyFlat, 153, 2, Candidate.ClassBias);
    Active = Candidate;
    ActiveGeneration = Generation;
    return true;
}

public final function bool ResetToBaked(int Generation)
{
    if (int(Role) != 3 || Generation <= ActiveGeneration) return false;
    Active = None;
    ActiveGeneration = Generation;
    return true;
}

defaultproperties
{
    bHidden=true
    bCollideActors=false
    bBlockActors=false
    RemoteRole=ENetRole.ROLE_None
}
