// Files stored inside the .exe. The numbers are used by Purrsuit.rc and by the code.
#pragma once

#define APP_ICON 1
#define CAT_VERTEX 10
#define CAT_PIXEL 11
#define STRETCH_VERTEX 12
#define STRETCH_PIXEL 13
// Sounds: 100 + 10 x the kind (in the order of `enum class Sound`) + the variant. Purr: 200.
#define PURR 200

#ifndef RC_INVOKED
#include <windows.h>
#include <cstddef>
#include <cstdint>

struct Resource {
    const uint8_t *data = nullptr;
    size_t size = 0;
    explicit Resource(int id) {
        if (HRSRC found = FindResourceW(nullptr, MAKEINTRESOURCEW(id), MAKEINTRESOURCEW(10) /* RCDATA */)) {
            size = SizeofResource(nullptr, found);
            data = static_cast<const uint8_t *>(LockResource(LoadResource(nullptr, found)));
        }
    }
};
#endif
