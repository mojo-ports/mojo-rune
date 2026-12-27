// Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/mmap.rs
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#ifndef _DARWIN_C_SOURCE
#define _DARWIN_C_SOURCE
#endif
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

typedef struct {
    int fd;
    struct stat metadata;
} RuneFontDescriptor;

static int is_symlink_error(int error) {
#if defined(__FreeBSD__) || defined(__DragonFly__)
    return error == EMLINK;
#elif defined(__NetBSD__)
    return error == EFTYPE;
#else
    return error == ELOOP;
#endif
}

RuneFontDescriptor *rune_font_file_open(const char *path, int nofollow, int *symlink_error) {
    *symlink_error = 0;
    const int flags = O_RDONLY | O_CLOEXEC | O_NONBLOCK | (nofollow ? O_NOFOLLOW : 0);
    int fd;
    do {
        fd = open(path, flags);
    } while (fd < 0 && errno == EINTR);
    if (fd < 0) {
        *symlink_error = nofollow && is_symlink_error(errno);
        return NULL;
    }
    struct stat metadata;
    if (fstat(fd, &metadata) < 0 || !S_ISREG(metadata.st_mode) || metadata.st_size < 0) {
        close(fd);
        return NULL;
    }
    RuneFontDescriptor *descriptor = malloc(sizeof(*descriptor));
    if (!descriptor) {
        close(fd);
        return NULL;
    }
    descriptor->fd = fd;
    descriptor->metadata = metadata;
    return descriptor;
}

void rune_font_file_close(RuneFontDescriptor *descriptor) {
    if (!descriptor) return;
    close(descriptor->fd);
    free(descriptor);
}

uint64_t rune_font_file_size(const RuneFontDescriptor *descriptor) {
    return (uint64_t)descriptor->metadata.st_size;
}

#if !defined(__APPLE__)
static char *canonical_path_matching_inode(const char *path, const struct stat *original) {
    char *canonical = realpath(path, NULL);
    if (!canonical) return NULL;
    struct stat metadata;
    if (lstat(canonical, &metadata) == 0 && S_ISREG(metadata.st_mode) &&
        metadata.st_dev == original->st_dev && metadata.st_ino == original->st_ino) {
        return canonical;
    }
    free(canonical);
    return NULL;
}
#endif

char *rune_font_file_canonical_path(const RuneFontDescriptor *descriptor, const char *path) {
    if (!descriptor->metadata.st_nlink) return NULL;
#if defined(__APPLE__)
    (void)path;
    char buffer[PATH_MAX] = {0};
    if (fcntl(descriptor->fd, F_GETPATH, buffer) < 0 || !buffer[0] ||
        !memchr(buffer, '\0', sizeof(buffer))) return NULL;
    return strdup(buffer);
#else
#if defined(__linux__)
    char link[64];
    snprintf(link, sizeof(link), "/proc/self/fd/%d", descriptor->fd);
    char target[PATH_MAX];
    ssize_t length = readlink(link, target, sizeof(target) - 1);
    if (length >= 0 && (size_t)length < sizeof(target) - 1) {
        static const char deleted[] = " (deleted)";
        target[length] = '\0';
        if (target[0] != '/' || target[1] == '/' ||
            ((size_t)length >= sizeof(deleted) - 1 &&
             strcmp(target + length - (sizeof(deleted) - 1), deleted) == 0)) {
            return NULL;
        }
        return strdup(target);
    }
#endif
    return canonical_path_matching_inode(path, &descriptor->metadata);
#endif
}

ssize_t rune_font_file_read(RuneFontDescriptor *descriptor, void *buffer, size_t count) {
    ssize_t result;
    do {
        result = read(descriptor->fd, buffer, count);
    } while (result < 0 && errno == EINTR);
    return result;
}

void *rune_font_file_map(const RuneFontDescriptor *descriptor, size_t length) {
    void *mapped = mmap(NULL, length, PROT_READ, MAP_PRIVATE, descriptor->fd, 0);
    return mapped == MAP_FAILED ? NULL : mapped;
}

void rune_font_file_unmap(void *address, size_t length) {
    munmap(address, length);
}
