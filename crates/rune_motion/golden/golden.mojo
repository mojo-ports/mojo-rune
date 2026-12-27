from rune_motion.easing import Easing, StepPosition
from rune_motion.spring import Spring


def main():
    var names: List[String] = ["ease", "ease_in", "overshoot", "steps_end4", "steps_both3"]
    var es = List[Easing]()
    es.append(Easing.ease())
    es.append(Easing.ease_in())
    es.append(Easing.overshoot())
    es.append(Easing.Steps(4, StepPosition.End))
    es.append(Easing.Steps(3, StepPosition.Both))
    for k in range(len(es)):
        for i in range(21):
            var x = Float32(i) / 20.0
            var r = es[k].eval_with_slope(x)
            print("E", names[k], x, r[0], r[1])
    var sn: List[String] = ["under", "crit", "over"]
    var bounces: List[Float32] = [0.3, 0.0, -0.5]
    for k in range(3):
        var sp = Spring(0.5, bounces[k])
        for i in range(21):
            var t = Float32(i) * 0.05
            var r = sp.sample(0.0, 0.0, 1.0, t)
            print("S", sn[k], t, r[0], r[1])
        print("T", sn[k], sp.settling_duration(0.002))
