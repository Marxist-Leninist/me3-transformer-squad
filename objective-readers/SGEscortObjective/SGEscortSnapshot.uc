class SGEscortSnapshot extends SGEscortReader abstract;

public static function bool Read(SFXWave_Operation Op, SFXPawn_Player Member, out SFXPawn Drone,
    out Actor Destination, out float ProximityRadius, out float TeamProgress,
    out bool MemberListed, out bool MemberInZone, out bool DroneArrived)
{
    local SFXGRI GRI;
    local PlayerController Host;
    local SFXTelemetryGameSession Session;
    local SFXObjective_MobileAnnex Marker;
    local SFXObjective_MobileAnnex Candidate;
    local Actor A;
    local int I;
    Drone = None;
    Destination = None;
    ProximityRadius = 0.0;
    TeamProgress = 0.0;
    MemberListed = false;
    MemberInZone = false;
    DroneArrived = false;
    if (Op == None || Member == None || Member.bDeleteMe || Member.WorldInfo == None ||
        Member.WorldInfo.bIsLobbyLevel || int(Member.Role) != 3 || !Op.IsActive || Op.IsLoading ||
        !Op.SuccessfullySpawnedObjectives || !Op.IsA('SFXEngagement_MobileAnnex_Base')) return false;
    GRI = SFXGRI(Member.WorldInfo.GRI);
    Host = Member.WorldInfo.GetALocalPlayerController();
    Session = class'SFXTelemetry'.static.GetInstanceGameSession();
    if (Host == None || Host.Pawn == None || !Host.IsLocalPlayerController() ||
        int(Host.Role) != 3 || Member.GetTeamNum() != Host.Pawn.GetTeamNum() || GRI == None ||
        !GRI.bMultiplayer || GRI.IsGameOver() || GRI.WaveCoordinator == None ||
        GRI.WaveCoordinator.WavesAreLoading || Op.WaveCoordinator != GRI.WaveCoordinator ||
        GRI.WaveCoordinator.ActiveWaves.Find(Op) < 0 || Session == None || !Session.bPrivateGame) return false;
    foreach Op.ObjectiveActors(A)
    {
        Candidate = SFXObjective_MobileAnnex(A);
        if (Candidate == None || Candidate.bDeleteMe || Candidate.WorldInfo != Member.WorldInfo ||
            Candidate.OwnerWave != Op || Candidate.MobileAnnexWave != Op || int(Candidate.Role) != 3) continue;
        if (Marker != None) return false;
        Marker = Candidate;
    }
    if (Marker == None || Marker.AnnexPawn == None || Marker.AnnexPawn.bDeleteMe ||
        Marker.AnnexPawn.bDestroyed || Marker.AnnexPawn.WorldInfo != Member.WorldInfo ||
        int(Marker.AnnexPawn.Role) != 3 || Marker.AnnexPawn.Objective != Marker ||
        Marker.AnnexDestination == None || Marker.AnnexDestination.bDeleteMe ||
        Marker.AnnexDestination.WorldInfo != Member.WorldInfo || Marker.ProximityRadius <= 0.0) return false;
    for (I = 0; I < Marker.PlayerInfos.Length; I++)
    {
        if (Marker.PlayerInfos[I].Player == Member)
        {
            if (MemberListed) return false;
            MemberListed = true;
            MemberInZone = Marker.PlayerInfos[I].bInProximity;
        }
    }
    Drone = Marker.AnnexPawn;
    Destination = Marker.AnnexDestination;
    ProximityRadius = Marker.ProximityRadius;
    TeamProgress = Marker.ObjectiveProgress;
    DroneArrived = Marker.bPawnArrived;
    return true;
}
