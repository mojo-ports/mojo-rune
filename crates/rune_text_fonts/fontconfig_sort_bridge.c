// Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/fontconfig_ffi.rs
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

#include <dlfcn.h>
#include <stdlib.h>

typedef struct FcConfig FcConfig;
typedef struct FcPattern FcPattern;
typedef struct FcCharSet FcCharSet;

typedef struct {
    int nfont;
    int sfont;
    FcPattern **fonts;
} FcFontSet;

typedef struct {
    void *library;
    FcConfig *config;
    FcPattern *pattern;
    FcPattern *prepared;
    FcFontSet *sorted;
    int cursor;
    void (*config_destroy)(FcConfig *);
    int (*config_substitute)(FcConfig *, FcPattern *, int);
    void (*default_substitute)(FcPattern *);
    FcFontSet *(*font_sort)(FcConfig *, FcPattern *, int, FcCharSet **, int *);
    FcPattern *(*font_render_prepare)(FcConfig *, FcPattern *, FcPattern *);
    void (*font_set_destroy)(FcFontSet *);
    FcPattern *(*pattern_create)(void);
    void (*pattern_destroy)(FcPattern *);
    int (*pattern_add_string)(FcPattern *, const char *, const unsigned char *);
    int (*pattern_get_string)(const FcPattern *, const char *, int, unsigned char **);
} RuneFcGenericQuery;

static void clear_sort(RuneFcGenericQuery *query) {
    if (query->prepared) query->pattern_destroy(query->prepared);
    if (query->sorted) query->font_set_destroy(query->sorted);
    if (query->pattern) query->pattern_destroy(query->pattern);
    query->prepared = NULL;
    query->sorted = NULL;
    query->pattern = NULL;
    query->cursor = 0;
}

void rune_fc_generic_query_close(RuneFcGenericQuery *query) {
    if (!query) return;
    clear_sort(query);
    if (query->config) query->config_destroy(query->config);
    if (query->library) dlclose(query->library);
    free(query);
}

RuneFcGenericQuery *rune_fc_generic_query_open(const char *library_override) {
    RuneFcGenericQuery *query = calloc(1, sizeof(*query));
    if (!query) return NULL;
    if (library_override && *library_override) {
        query->library = dlopen(library_override, RTLD_LAZY | RTLD_LOCAL);
    } else {
        query->library = dlopen("libfontconfig.so.1", RTLD_LAZY | RTLD_LOCAL);
        if (!query->library) {
            query->library = dlopen("libfontconfig.so", RTLD_LAZY | RTLD_LOCAL);
        }
    }
    if (!query->library) goto fail;

    FcConfig *(*init_load_config)(void) = dlsym(query->library, "FcInitLoadConfig");
    int (*config_build_fonts)(FcConfig *) = dlsym(query->library, "FcConfigBuildFonts");
    if (!init_load_config || !config_build_fonts) goto fail;

#define LOAD(field, name)                                      \
    do {                                                       \
        query->field = dlsym(query->library, name);              \
        if (!query->field) goto fail;                           \
    } while (0)
    LOAD(config_destroy, "FcConfigDestroy");
    LOAD(config_substitute, "FcConfigSubstitute");
    LOAD(default_substitute, "FcDefaultSubstitute");
    LOAD(font_sort, "FcFontSort");
    LOAD(font_render_prepare, "FcFontRenderPrepare");
    LOAD(font_set_destroy, "FcFontSetDestroy");
    LOAD(pattern_create, "FcPatternCreate");
    LOAD(pattern_destroy, "FcPatternDestroy");
    LOAD(pattern_add_string, "FcPatternAddString");
    LOAD(pattern_get_string, "FcPatternGetString");
#undef LOAD

    query->config = init_load_config();
    if (!query->config || !config_build_fonts(query->config)) goto fail;
    return query;

fail:
    rune_fc_generic_query_close(query);
    return NULL;
}

int rune_fc_generic_query_begin(RuneFcGenericQuery *query, const unsigned char *generic) {
    if (!query) return 0;
    clear_sort(query);
    query->pattern = query->pattern_create();
    if (!query->pattern) return 0;
    query->pattern_add_string(query->pattern, "family", generic);
    query->config_substitute(query->config, query->pattern, 0); // FcMatchPattern
    query->default_substitute(query->pattern);
    int result = 0;
    query->sorted = query->font_sort(query->config, query->pattern, 1, NULL, &result);
    if (!query->sorted || result != 0 || !query->sorted->fonts) { // FcResultMatch
        clear_sort(query);
        return 0;
    }
    return 1;
}

const unsigned char *rune_fc_generic_query_next(RuneFcGenericQuery *query) {
    if (!query || !query->sorted) return NULL;
    if (query->prepared) {
        query->pattern_destroy(query->prepared);
        query->prepared = NULL;
    }
    while (query->cursor < query->sorted->nfont) {
        FcPattern *font = query->sorted->fonts[query->cursor++];
        if (!font) continue;
        query->prepared = query->font_render_prepare(query->config, query->pattern, font);
        if (!query->prepared) continue;
        unsigned char *family = NULL;
        if (query->pattern_get_string(query->prepared, "family", 0, &family) == 0 && family) {
            return family; // Borrowed from prepared until the next call.
        }
        query->pattern_destroy(query->prepared);
        query->prepared = NULL;
    }
    clear_sort(query);
    return NULL;
}
