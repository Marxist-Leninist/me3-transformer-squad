class SGIndependentSquadSpectatorTarget extends Actor;

// Marker for the host's passive spectating and match rules. Instigator is
// maintained by the spawner only while the exact owned teammate stands.
defaultproperties
{
    Tag='SGIndependentSquadWatchTarget'
    RemoteRole=ENetRole.ROLE_None
    bHidden=true
    bCollideActors=false
    bBlockActors=false
}
