class SGEnemyBoundedAdvance extends SFXAICmd_MoveToGoal within SFXAI_Core;

// A higher-priority native child may take over while the movement request is active.
// Let the child finish. Expired movement pops itself before it can resume.
var bool bWithdrawn;
var float StopAt;

public event function Resumed(name OldCommandName)
{
    if (bWithdrawn || Outer.WorldInfo == None || Outer.WorldInfo.GameTimeSeconds >= StopAt)
    {
        Outer.PopCommand(Self);
        return;
    }
    Super.Resumed(OldCommandName);
}
