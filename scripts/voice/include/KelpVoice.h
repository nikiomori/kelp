// What Kelp hears with (TinyASR: tinyasr.h, its own) and speaks with (Pokka).
#ifndef KELP_VOICE_H
#define KELP_VOICE_H
#include <stdbool.h>
#include <stddef.h>
#include "tinyasr.h"

typedef struct kelp_mouth kelp_mouth;

// A folder with Pokka's model. NULL when it can't be read, with the reason in `error`.
kelp_mouth *_Nullable kelp_mouth_load(const char *_Nonnull folder, char *_Nonnull error, size_t length);
void kelp_mouth_free(kelp_mouth *_Nullable mouth);
// Speaks `text` (Japanese in kana only): `emit` gets the sound as it is made, 24 kHz mono, on the calling thread, and returns false to end it.
// One at a time for each mouth. False when it failed, with the reason in `error`.
bool kelp_mouth_say(const kelp_mouth *_Nonnull mouth, const char *_Nonnull text, const char *_Nonnull language,
                    const char *_Nonnull voice, void *_Nullable user,
                    bool (*_Nonnull emit)(void *_Nullable user, const float *_Nonnull samples, size_t count),
                    char *_Nonnull error, size_t length);
#endif
