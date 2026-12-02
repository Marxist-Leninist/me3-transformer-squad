// A single attention readout for optional hostile infantry movement in ME3.
class SGME3EnemyPolicy extends Object abstract;

var array<float> AttentionScore;
var array<float> HiddenRows;
var array<float> HiddenBias;
var array<float> Classifier;
var array<float> ClassBias;

// TRUE = request an advance. FALSE leaves the game's native decision in place.
// Caller must first verify private-host authority, a living eligible infantry
// pawn, the target's identity and the encounter phase. Time/rate limits are
// owned by the controller, which also handles an unsuccessful movement command.
static final function bool ShouldAdvance(float DistanceUU, bool bCanSeeTarget,
                                         float HealthFraction, bool bInCover,
                                         out float Confidence, optional SGHotCheckpoint Profile)
{
    if (Profile != None)
    {
        return ShouldAdvanceTables(DistanceUU, bCanSeeTarget, HealthFraction, bInCover, Confidence,
            Profile.AttentionScore, Profile.HiddenRows, Profile.HiddenBias, Profile.Classifier, Profile.ClassBias);
    }
    return ShouldAdvanceTables(DistanceUU, bCanSeeTarget, HealthFraction, bInCover, Confidence,
        default.AttentionScore, default.HiddenRows, default.HiddenBias, default.Classifier, default.ClassBias);
}

static final function bool ShouldAdvanceTables(float DistanceUU, bool bCanSeeTarget,
                                         float HealthFraction, bool bInCover,
                                         out float Confidence,
    out array<float> WAttentionScore, out array<float> WHiddenRows, out array<float> WHiddenBias, out array<float> WClassifier, out array<float> WClassBias)
{
    local float Features[4];
    local float Attention[5];
    local float Weighted[9];
    local float Logits[2];
    local float Largest;
    local float Total;
    local float Hidden;
    local float Magnitude;
    local int I;
    local int J;
    local int Best;

    Confidence = 0.0;
    if (!(DistanceUU >= 0.0 && DistanceUU <= 3000.0 &&
          HealthFraction >= 0.0 && HealthFraction <= 1.0))
    {
        return FALSE;
    }
    if (WAttentionScore.Length != 9 || WHiddenRows.Length != 108 ||
        WHiddenBias.Length != 12 || WClassifier.Length != 24 ||
        WClassBias.Length != 2)
    {
        return FALSE;
    }
    Features[0] = DistanceUU / 3000.0;
    if (bCanSeeTarget) Features[1] = 1.0;
    Features[2] = HealthFraction;
    if (bInCover) Features[3] = 1.0;

    // Four single-feature tokens and one learned readout token.
    for (I = 0; I < 5; I++) Attention[I] = WAttentionScore[4 + I];
    for (I = 0; I < 4; I++) Attention[I] += Features[I] * WAttentionScore[I];
    Largest = Attention[0];
    for (I = 1; I < 5; I++) Largest = FMax(Largest, Attention[I]);
    Total = 0.0;
    for (I = 0; I < 5; I++)
    {
        Attention[I] = Exp(Attention[I] - Largest);
        Total += Attention[I];
    }
    for (I = 0; I < 5; I++) Weighted[4 + I] = Attention[I] / Total;
    for (I = 0; I < 4; I++) Weighted[I] = Features[I] * Weighted[4 + I];

    Logits[0] = WClassBias[0];
    Logits[1] = WClassBias[1];
    for (J = 0; J < 12; J++)
    {
        Hidden = WHiddenBias[J];
        for (I = 0; I < 9; I++) Hidden += Weighted[I] * WHiddenRows[I * 12 + J];
        Magnitude = Exp(-2.0 * Abs(Hidden));
        if (Hidden < 0)
        {
            Hidden = (Magnitude - 1.0) / (1.0 + Magnitude);
        }
        else
        {
            Hidden = (1.0 - Magnitude) / (1.0 + Magnitude);
        }
        Logits[0] += Hidden * WClassifier[2 * J];
        Logits[1] += Hidden * WClassifier[2 * J + 1];
    }
    Best = 0;
    if (Logits[1] > Logits[0]) Best = 1;
    Confidence = 1.0 / (1.0 + Exp(Logits[1 - Best] - Logits[Best]));
    return Best == 1 && Confidence >= 0.82 && DistanceUU > 600.0 &&
           HealthFraction >= 0.4 && !(bInCover && bCanSeeTarget);
}

defaultproperties
{
    AttentionScore = (-3.126247, -0.5309563, -13.484646, 0.45557117, 1.1077746, -0.39567643, 5.6919355, -1.9810114,
        -1.6427974)
    HiddenRows = (-6.9736, -6.513971, -7.593404, -5.6632648, 7.078079, 8.554223, -7.659643, 6.6049438,
        -6.3513536, 7.2782497, 7.9735785, -6.0859137, 3.7576885, 3.5008337, 4.167336, 3.0366855,
        -3.8141112, -4.6749725, 4.134449, -3.631135, 3.4589443, -3.8723073, -4.3839245, 3.2697685,
        -11.981985, -11.100825, -12.862485, -9.770274, 12.066428, 14.500947, -13.226216, 11.058842,
        -10.5749445, 12.615148, 13.23909, -10.385798, 3.672615, 3.4955876, 4.1505146, 3.0535629,
        -3.8384714, -4.686772, 4.1343617, -3.5791712, 3.4314141, -3.8777075, -4.3564577, 3.3060749,
        2.8080752, 2.622553, 3.0389183, 2.2438288, -2.8284552, -3.4321492, 3.0169816, -2.7100422,
        2.620811, -2.8725462, -3.2458308, 2.4347003, -2.3439064, -2.2199938, -2.6543658, -1.9513298,
        2.490622, 2.9845567, -2.570255, 2.3187747, -2.2001321, 2.3927016, 2.7404761, -2.0770557,
        4.683177, 4.2822456, 5.0426025, 3.77903, -4.6434793, -5.6755047, 5.169827, -4.331399,
        4.1033673, -4.90239, -5.1934943, 4.0155225, -2.0057387, -1.7417587, -2.193062, -1.5997216,
        1.8822029, 2.5196939, -2.2759266, 1.8497548, -1.7181399, 2.1865609, 2.274502, -1.7222888,
        -3.2532184, -3.0650058, -3.6703398, -2.70451, 3.445979, 3.9961026, -3.645199, 3.05913,
        -2.8532426, 3.3135421, 3.7045946, -2.7938669)
    HiddenBias = (0.5812785, 0.5929801, 0.76945573, 0.47793746, -0.7948744, -0.986469, 0.71307606, -0.71474767,
        0.5926018, -0.7219681, -0.64771795, 0.7263103)
    Classifier = (0.6887334, -0.35476774, 0.4990214, -0.685819, 0.672557, -0.4257812, 0.5839529, -0.47780913,
        -0.88209105, 0.26133025, -0.54637617, 0.3951979, 0.35255793, -0.53896624, -0.31140506, 0.45565245,
        0.24901286, -0.48081526, -0.5985321, 0.71256584, -0.32101867, 0.5853766, 0.68046767, -0.24786942)
    ClassBias = (-0.13928641, -0.14015664)
}
