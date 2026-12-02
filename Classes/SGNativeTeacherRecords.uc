class SGNativeTeacherRecords extends Actor;
var array<Pawn> ControlledPawns;
function bool Register(Pawn P)
{
    if (ControlledPawns.Find(P) >= 0) return true;
    if (ControlledPawns.Length >= 512) return false;
    ControlledPawns.AddItem(P);
    return true;
}
defaultproperties
{
    bHidden=true
    bCollideActors=false
    bBlockActors=false
    RemoteRole=ENetRole.ROLE_None
}
