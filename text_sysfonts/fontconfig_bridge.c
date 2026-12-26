// Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/fontconfig_ffi.rs
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

#include <dlfcn.h>
#include <stdlib.h>

typedef struct FcConfig FcConfig;
typedef struct FcPattern FcPattern;
typedef struct FcRange FcRange;

// Layout from fontconfig.h. The rest of the fontconfig objects are opaque.
typedef struct {
    int nfont;
    int sfont;
    FcPattern **fonts;
} FcFontSet;

typedef struct {
    void *library;
    FcConfig *config;
    FcFontSet *fonts;
    void (*destroy_config)(FcConfig *);
    int (*get_string)(const FcPattern *, const char *, int, const unsigned char **);
    int (*get_integer)(const FcPattern *, const char *, int, int *);
    int (*get_range)(const FcPattern *, const char *, int, FcRange **);
    int (*range_get_double)(const FcRange *, double *, double *);
} RuneFcCatalog;

void rune_fc_close(RuneFcCatalog *catalog) {
    if (!catalog) return;
    if (catalog->config) catalog->destroy_config(catalog->config);
    if (catalog->library) dlclose(catalog->library);
    free(catalog);
}

RuneFcCatalog *rune_fc_open(const char *library_override) {
    RuneFcCatalog *catalog = calloc(1, sizeof(*catalog));
    if (!catalog) return NULL;
    if (library_override && *library_override) {
        catalog->library = dlopen(library_override, RTLD_LAZY | RTLD_LOCAL);
    } else {
        catalog->library = dlopen("libfontconfig.so.1", RTLD_LAZY | RTLD_LOCAL);
        if (!catalog->library) {
            catalog->library = dlopen("libfontconfig.so", RTLD_LAZY | RTLD_LOCAL);
        }
    }
    if (!catalog->library) goto fail;

    FcConfig *(*init_config)(void) = dlsym(catalog->library, "FcInitLoadConfig");
    int (*build_fonts)(FcConfig *) = dlsym(catalog->library, "FcConfigBuildFonts");
    FcFontSet *(*get_fonts)(FcConfig *, int) = dlsym(catalog->library, "FcConfigGetFonts");
    catalog->destroy_config = dlsym(catalog->library, "FcConfigDestroy");
    catalog->get_string = dlsym(catalog->library, "FcPatternGetString");
    catalog->get_integer = dlsym(catalog->library, "FcPatternGetInteger");
    catalog->get_range = dlsym(catalog->library, "FcPatternGetRange");
    catalog->range_get_double = dlsym(catalog->library, "FcRangeGetDouble");

    if (!init_config || !build_fonts || !get_fonts || !catalog->destroy_config ||
        !catalog->get_string || !catalog->get_integer) goto fail;
    catalog->config = init_config();
    if (!catalog->config || !build_fonts(catalog->config)) goto fail;
    catalog->fonts = get_fonts(catalog->config, 0); // FcSetSystem
    return catalog;

fail:
    rune_fc_close(catalog);
    return NULL;
}

int rune_fc_count(const RuneFcCatalog *catalog) {
    return catalog->fonts && catalog->fonts->fonts ? catalog->fonts->nfont : 0;
}

const FcPattern *rune_fc_pattern(const RuneFcCatalog *catalog, int index) {
    return catalog->fonts->fonts[index];
}

const unsigned char *rune_fc_string(const RuneFcCatalog *catalog,
                                    const FcPattern *pattern, const char *key, int index) {
    const unsigned char *out = NULL;
    if (catalog->get_string(pattern, key, index, &out) != 0) return NULL;
    return out;
}

int rune_fc_integer(const RuneFcCatalog *catalog,
                    const FcPattern *pattern, const char *key, int *out) {
    return catalog->get_integer(pattern, key, 0, out); // FcResultMatch = 0
}

int rune_fc_weight_range(const RuneFcCatalog *catalog,
                         const FcPattern *pattern, double *out) {
    if (!catalog->get_range || !catalog->range_get_double) return 0;
    FcRange *range = NULL;
    if (catalog->get_range(pattern, "weight", 0, &range) != 0 || !range) return 0;
    return catalog->range_get_double(range, &out[0], &out[1]);
}
