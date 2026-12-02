class SGHotBankAccess extends Object abstract;

// A single game-thread pointer publishes both roles. All worlds initially
// use their built-in frozen policies; map travel starts a new generation.
static final function SGHotBank FindOrCreate(Actor Context)
{
    local SGHotBank Bank;
    if (Context == None || Context.WorldInfo == None || int(Context.Role) != 3) return None;
    foreach Context.AllActors(class'SGHotBank', Bank)
    {
        if (Bank != None && !Bank.bDeleteMe && Bank.WorldInfo == Context.WorldInfo) return Bank;
    }
    return Context.Spawn(class'SGHotBank');
}

