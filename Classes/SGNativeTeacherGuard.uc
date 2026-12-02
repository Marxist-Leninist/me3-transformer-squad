class SGNativeTeacherGuard extends Object abstract;



static final function bool Mark(Pawn P)
{
    local SGNativeTeacherRecords G;
    if (P == None || int(P.Role) != 3) return false;
    foreach P.AllActors(class'SGNativeTeacherRecords', G)
    {
        if (!G.bDeleteMe) return G.Register(P);
    }
    G = P.Spawn(class'SGNativeTeacherRecords');
    return G != None && G.Register(P);
}
static final function bool Clean(Pawn P)
{
    local SGNativeTeacherRecords G;
    if (P == None) return false;
    foreach P.AllActors(class'SGNativeTeacherRecords', G)
    {
        if (!G.bDeleteMe && G.ControlledPawns.Find(P) >= 0) return false;
    }
    return true;
}
static final function bool HordeOnly(SFXGRI GRI)
{
    local SFXWave W;
    local bool Active;
    if (GRI == None || !GRI.bMultiplayer || GRI.IsGameOver() ||
        GRI.WaveCoordinator == None || GRI.WaveCoordinator.WavesAreLoading || GRI.IsOperationWave()) return false;
    foreach GRI.WaveCoordinator.ActiveWaves(W)
    {
        if (W == None || W.IsLoading) return false;
        if (W.IsActive)
        {
            if (!W.IsA('SFXWave_Horde')) return false;
            Active = true;
        }
    }
    return Active;
}
