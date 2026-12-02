class SGHotModeState extends Actor;

var bool bHaveOffer;
var bool bApplied;
var int Revision;
var bool bAlliesModel;
var bool bEnemiesModel;
var bool bCollectTeacher;

defaultproperties
{
    RemoteRole=ENetRole.ROLE_None
    bHidden=true
    bCollideActors=false
    bBlockActors=false
}
