// Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/fontconfig_ffi.rs
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

#include <dlfcn.h>
#include <stdint.h>
#include <stdlib.h>

typedef struct FcConfig FcConfig;
typedef struct FcPattern FcPattern;
typedef struct FcCharSet FcCharSet;
typedef struct FcLangSet FcLangSet;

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
    FcCharSet *sample;
    FcLangSet *language;
    int cursor;

    void (*config_destroy)(FcConfig *);
    int (*config_substitute)(FcConfig *, FcPattern *, int);
    void (*default_substitute)(FcPattern *);
    FcFontSet *(*font_sort)(FcConfig *, FcPattern *, int, FcCharSet **, int *);
    FcPattern *(*font_render_prepare)(FcConfig *, FcPattern *, FcPattern *);
    void (*font_set_destroy)(FcFontSet *);
    FcPattern *(*pattern_create)(void);
    void (*pattern_destroy)(FcPattern *);
    int (*pattern_add_charset)(FcPattern *, const char *, const FcCharSet *);
    int (*pattern_add_langset)(FcPattern *, const char *, const FcLangSet *);
    int (*pattern_get_string)(const FcPattern *, const char *, int, unsigned char **);
    int (*pattern_get_charset)(const FcPattern *, const char *, int, FcCharSet **);
    FcCharSet *(*charset_create)(void);
    void (*charset_destroy)(FcCharSet *);
    int (*charset_add_char)(FcCharSet *, uint32_t);
    uint32_t (*charset_count)(const FcCharSet *);
    uint32_t (*charset_intersect_count)(const FcCharSet *, const FcCharSet *);
    FcLangSet *(*langset_create)(void);
    void (*langset_destroy)(FcLangSet *);
    int (*langset_add)(FcLangSet *, const unsigned char *);
} RuneFcScriptQuery;

void rune_fc_script_query_end(RuneFcScriptQuery *query) {
    if (!query) return;
    if (query->prepared) query->pattern_destroy(query->prepared);
    if (query->sorted) query->font_set_destroy(query->sorted);
    if (query->pattern) query->pattern_destroy(query->pattern);
    if (query->sample) query->charset_destroy(query->sample);
    if (query->language) query->langset_destroy(query->language);
    query->prepared = NULL;
    query->sorted = NULL;
    query->pattern = NULL;
    query->sample = NULL;
    query->language = NULL;
    query->cursor = 0;
}

void rune_fc_script_query_close(RuneFcScriptQuery *query) {
    if (!query) return;
    rune_fc_script_query_end(query);
    if (query->config) query->config_destroy(query->config);
    if (query->library) dlclose(query->library);
    free(query);
}

RuneFcScriptQuery *rune_fc_script_query_open(const char *library_override) {
    RuneFcScriptQuery *query = calloc(1, sizeof(*query));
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
    LOAD(pattern_add_charset, "FcPatternAddCharSet");
    LOAD(pattern_add_langset, "FcPatternAddLangSet");
    LOAD(pattern_get_string, "FcPatternGetString");
    LOAD(pattern_get_charset, "FcPatternGetCharSet");
    LOAD(charset_create, "FcCharSetCreate");
    LOAD(charset_destroy, "FcCharSetDestroy");
    LOAD(charset_add_char, "FcCharSetAddChar");
    LOAD(charset_count, "FcCharSetCount");
    LOAD(charset_intersect_count, "FcCharSetIntersectCount");
    LOAD(langset_create, "FcLangSetCreate");
    LOAD(langset_destroy, "FcLangSetDestroy");
    LOAD(langset_add, "FcLangSetAdd");
#undef LOAD

    query->config = init_load_config();
    if (!query->config || !config_build_fonts(query->config)) goto fail;
    return query;

fail:
    rune_fc_script_query_close(query);
    return NULL;
}

int rune_fc_script_query_begin(
    RuneFcScriptQuery *query,
    const unsigned char *locale,
    const uint32_t *sample,
    size_t sample_count,
    uint32_t *sample_len
) {
    if (!query) return 0;
    rune_fc_script_query_end(query);
    query->pattern = query->pattern_create();
    if (!query->pattern) return 0;
    if (locale && *locale) {
        query->language = query->langset_create();
        if (query->language) {
            query->langset_add(query->language, locale);
            query->pattern_add_langset(query->pattern, "lang", query->language);
        }
    }
    if (sample_count) {
        query->sample = query->charset_create();
        if (query->sample) {
            for (size_t i = 0; i < sample_count; ++i) {
                query->charset_add_char(query->sample, sample[i]);
            }
            query->pattern_add_charset(query->pattern, "charset", query->sample);
        }
    }
    *sample_len = query->sample ? query->charset_count(query->sample) : 0;
    query->config_substitute(query->config, query->pattern, 0); // FcMatchPattern
    query->default_substitute(query->pattern);
    int result = 0;
    // Keep untrimmed candidates so broad fonts cannot hide a shaping-capable font.
    query->sorted = query->font_sort(query->config, query->pattern, 0, NULL, &result);
    if (!query->sorted || result != 0 || !query->sorted->fonts) { // FcResultMatch
        rune_fc_script_query_end(query);
        return 0;
    }
    return 1;
}

const unsigned char *rune_fc_script_query_next(RuneFcScriptQuery *query, uint32_t *covered) {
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
            FcCharSet *actual = NULL;
            *covered = 0;
            // Coverage comes from the original font, before the query pattern is merged.
            if (query->sample && query->pattern_get_charset(font, "charset", 0, &actual) == 0 && actual) {
                *covered = query->charset_intersect_count(actual, query->sample);
            }
            return family; // Borrowed from prepared until next or end.
        }
        query->pattern_destroy(query->prepared);
        query->prepared = NULL;
    }
    return NULL;
}

const unsigned char *rune_fc_script_query_capability(RuneFcScriptQuery *query, int index) {
    if (!query || !query->prepared) return NULL;
    unsigned char *value = NULL;
    if (query->pattern_get_string(query->prepared, "capability", index, &value) == 0) {
        return value;
    }
    return NULL;
}
