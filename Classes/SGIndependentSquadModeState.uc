class SGIndependentSquadModeState extends Actor;

// Map-scoped record of explicit control before the automatic host probe fires.
var bool bManualAllies;
var bool bManualEnemy;

defaultproperties
{
    RemoteRole=ENetRole.ROLE_None
    bHidden=true
    bCollideActors=false
    bBlockActors=false
}
