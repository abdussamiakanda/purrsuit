// Used by build.bat: CompileShader IN ENTRY TARGET OUT
// The compiler itself, d3dcompiler_47.dll, is part of Windows.
#include <windows.h>
#include <d3dcompiler.h>
#include <cstdio>
#include <string>

int main(int count, char **words) {
    if (count != 5) return 2;
    std::string source;
    if (FILE *f = fopen(words[1], "rb")) {
        char part[4096];
        while (size_t n = fread(part, 1, sizeof part, f)) source.append(part, n);
        fclose(f);
    }
    ID3DBlob *code = nullptr, *messages = nullptr;
    const HRESULT h = D3DCompile(source.data(), source.size(), words[1], nullptr, nullptr, words[2], words[3], D3DCOMPILE_OPTIMIZATION_LEVEL3, 0, &code, &messages);
    if (messages) fputs(static_cast<const char *>(messages->GetBufferPointer()), stderr);
    if (FAILED(h)) return 1;
    FILE *f = fopen(words[4], "wb");
    if (!f || fwrite(code->GetBufferPointer(), 1, code->GetBufferSize(), f) != code->GetBufferSize()) return 1;
    return fclose(f) == 0 ? 0 : 1;
}
