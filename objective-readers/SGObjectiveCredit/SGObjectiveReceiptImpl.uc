class SGObjectiveReceiptImpl extends SGObjectiveReceiptReader abstract;

public static function bool Carries(Actor Item, SFXPawn_Player Player)
{
    local SFXObjective_Retrieve_PickupObject Pickup;
    Pickup = SFXObjective_Retrieve_PickupObject(Item);
    return Pickup != None && Player != None && Pickup.WorldInfo == Player.WorldInfo &&
           !Pickup.bDeleteMe && int(Pickup.Role) == 3 && Pickup.PickedUpBy == Player;
}

public static function bool Delivered(Actor Item, SFXPawn_Player Player)
{
    local SFXObjective_Retrieve_PickupObject Pickup;
    Pickup = SFXObjective_Retrieve_PickupObject(Item);
    // Original authority-only drop-zone Touch calls ReplicatePickupObjectEvent(EPO_Retrieved,
    // Player) before PickupDroppedOff records this exact item and RemovePickupObject clears PickedUpBy.
    return Pickup != None && Player != None && Pickup.WorldInfo == Player.WorldInfo && !Pickup.bDeleteMe &&
           int(Pickup.Role) == 3 && int(Pickup.ReplicatedPickupObjectInfo.EPOEvent) == 2 &&
           Pickup.ReplicatedPickupObjectInfo.PickedUpBy == Player;
}

public static function bool Disabled(Actor Device, SFXPawn_Player Player)
{
    local SFXObjective_Disarm_Base Bomb;
    Bomb = SFXObjective_Disarm_Base(Device);
    return Bomb != None && Player != None && Bomb.WorldInfo == Player.WorldInfo &&
           !Bomb.bDeleteMe && int(Bomb.Role) == 3 && Bomb.DisarmedBy == Player;
}
