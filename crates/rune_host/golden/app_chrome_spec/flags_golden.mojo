# Golden driver: prints the same lines as golden/app_chrome_spec/main.rs (upstream app/flags.rs)
# for the default build with debug assertions and the `devtools` feature.
from rune_host.app.flags import FlagSpec, dev_tooling_enabled, flags


def bool_text(v: Bool) -> String:
    return "true" if v else "false"


def kind_text(kind: Int) -> String:
    if kind == 0:
        return "none"
    if kind == 1:
        return "required"
    return "optional"


def main():
    print("dev_tooling_enabled=" + bool_text(dev_tooling_enabled()))
    var list = flags()
    print("count=" + String(len(list)))
    for f in list:
        print(
            f.name + "\t" + f.short + "\t" + kind_text(f.value.kind) + "\t" + f.value.placeholder
            + "\t" + f.description + "\t" + f.feature + "\t" + bool_text(f.repeatable)
            + "\t" + bool_text(f.experimental)
        )
