class SGObjectiveReceiptReader extends Object abstract;

// Private match callers late-load the concrete reader only while the stock
// objective and its class package are resident. Missing readers return false.
public static function bool Carries(Actor Item, SFXPawn_Player Player) { return false; }
public static function bool Delivered(Actor Item, SFXPawn_Player Player) { return false; }
public static function bool Disabled(Actor Device, SFXPawn_Player Player) { return false; }
