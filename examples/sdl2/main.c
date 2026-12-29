/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: MIT
 *
 * SDL2 on both consoles from one source: colour bars, a square that the left stick moves, a light for every button
 * and trigger, * and a tone while CROSS is held. OPTIONS held for a second ends it.
 */
#include <SDL.h>
#include <math.h>
#include <stdint.h>

extern int32_t sceKernelDebugOutText(uint64_t channel, const char *text);

static void log_line(void *user, int category, SDL_LogPriority priority, const char *message)
{
    char line[600];
    (void)user, (void)category, (void)priority;
    SDL_snprintf(line, sizeof line, "SDL2 %s\n", message);
    sceKernelDebugOutText(0, line);
}

static SDL_atomic_t tone;

static void mix(void *user, Uint8 *stream, int bytes)
{
    static double phase, level;
    Sint16 *out = (Sint16 *)stream;
    (void)user;
    for (int i = 0; i < bytes / 4; i++) {
        level += ((SDL_AtomicGet(&tone) ? 0.4 : 0.0) - level) * 0.005; /* no click */
        phase += 2 * M_PI * 660 / 48000;
        out[2 * i] = out[2 * i + 1] = (Sint16)(sin(phase) * level * 32767);
    }
}

static int fail(const char *what)
{
    SDL_Log("FAILED %s: %s", what, SDL_GetError());
    return 1;
}

int main(int argc, char *argv[])
{
    static const SDL_Color bars[] = {
        { 255, 0, 0, 255 }, { 0, 255, 0, 255 }, { 0, 0, 255, 255 }, { 255, 255, 255, 255 }, { 128, 128, 128, 255 }, { 0, 0, 0, 255 }
    };
    const int count = (int)SDL_arraysize(bars);
    SDL_RendererInfo info;
    SDL_GameController *pad = NULL;
    int w, h, frames = 0, running = 1;
    Uint32 options = 0;
    Uint64 since;

    (void)argc, (void)argv;
    SDL_LogSetOutputFunction(log_line, NULL);
    SDL_Log("start");
    if (SDL_Init(SDL_INIT_VIDEO | SDL_INIT_AUDIO | SDL_INIT_GAMECONTROLLER) < 0) return fail("SDL_Init");

    SDL_Window *window = SDL_CreateWindow("orbsdk", 0, 0, 1920, 1080, 0);
    if (!window) return fail("SDL_CreateWindow");
    SDL_Renderer *renderer = SDL_CreateRenderer(window, -1, SDL_RENDERER_PRESENTVSYNC);
    if (!renderer) return fail("SDL_CreateRenderer");
    SDL_GetRendererInfo(renderer, &info);
    SDL_GetRendererOutputSize(renderer, &w, &h);
    SDL_Log("video %s, renderer %s, %dx%d", SDL_GetCurrentVideoDriver(), info.name, w, h);

    const SDL_AudioSpec want = { .freq = 48000, .format = AUDIO_S16LSB, .channels = 2, .samples = 512, .callback = mix };
    const SDL_AudioDeviceID audio = SDL_OpenAudioDevice(NULL, 0, &want, NULL, 0);
    if (!audio) fail("SDL_OpenAudioDevice");
    else SDL_PauseAudioDevice(audio, 0);
    SDL_Log("audio %s, %d joysticks", audio ? SDL_GetCurrentAudioDriver() : "none", SDL_NumJoysticks());

    since = SDL_GetTicks64();
    while (running) {
        SDL_Event e;
        while (SDL_PollEvent(&e)) {
            if (e.type == SDL_QUIT) running = 0;
            if (e.type == SDL_CONTROLLERDEVICEADDED && !pad) {
                pad = SDL_GameControllerOpen(e.cdevice.which);
                SDL_Log("pad: %s, type %d", pad ? SDL_GameControllerName(pad) : SDL_GetError(), pad ? SDL_GameControllerGetType(pad) : -1);
            }
            if (e.type == SDL_CONTROLLERBUTTONDOWN) SDL_Log("button %s", SDL_GameControllerGetStringForButton(e.cbutton.button));
        }
        SDL_AtomicSet(&tone, pad && SDL_GameControllerGetButton(pad, SDL_CONTROLLER_BUTTON_A));

        for (int i = 0; i < count; i++) {
            const SDL_Rect r = { w * i / count, 0, w * (i + 1) / count - w * i / count, h };
            SDL_SetRenderDrawColor(renderer, bars[i].r, bars[i].g, bars[i].b, 255);
            SDL_RenderFillRect(renderer, &r);
        }
        /* The triggers are axes in SDL; their two lights are the ones above the row. */
        for (int b = 0; b < SDL_CONTROLLER_BUTTON_MAX + 2; b++) {
            const int trigger = b - SDL_CONTROLLER_BUTTON_MAX;
            const SDL_Rect r = { 60 + (trigger < 0 ? b : trigger) * 85, trigger < 0 ? h - 120 : h - 205, 60, 60 };
            const int down = pad && (trigger < 0 ? SDL_GameControllerGetButton(pad, (SDL_GameControllerButton)b)
                                                 : SDL_GameControllerGetAxis(pad, trigger ? SDL_CONTROLLER_AXIS_TRIGGERRIGHT : SDL_CONTROLLER_AXIS_TRIGGERLEFT) > 8000);
            SDL_SetRenderDrawColor(renderer, down ? 255 : 40, down ? 200 : 40, 40, 255);
            SDL_RenderFillRect(renderer, &r);
        }
        const int x = pad ? SDL_GameControllerGetAxis(pad, SDL_CONTROLLER_AXIS_LEFTX) : 0;
        const int y = pad ? SDL_GameControllerGetAxis(pad, SDL_CONTROLLER_AXIS_LEFTY) : 0;
        const SDL_Rect square = { w / 2 - 60 + x * (w / 2 - 100) / 32768, h / 2 - 60 + y * (h / 2 - 200) / 32768, 120, 120 };
        SDL_SetRenderDrawColor(renderer, 255, 0, 255, 255);
        SDL_RenderFillRect(renderer, &square);
        SDL_RenderPresent(renderer);

        if (++frames == 300) {
            const Uint64 now = SDL_GetTicks64();
            SDL_Log("300 frames in %u ms", (unsigned)(now - since));
            since = now;
            frames = 0;
        }
        if (!pad || !SDL_GameControllerGetButton(pad, SDL_CONTROLLER_BUTTON_START)) options = 0;
        else if (!options) options = SDL_GetTicks();
        else if (SDL_GetTicks() - options > 1000) running = 0;
    }

    if (audio) SDL_CloseAudioDevice(audio);
    if (pad) SDL_GameControllerClose(pad);
    SDL_DestroyRenderer(renderer);
    SDL_DestroyWindow(window);
    SDL_Quit();
    SDL_Log("done");
    return 0;
}
