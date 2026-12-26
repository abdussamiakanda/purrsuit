// Draws the cat with Direct3D 11 and hands back the pixels, for a layered window or an image.
#pragma once
#include <d3d11.h>
#include <chrono>
#include <cstring>
#include "Resources.h"
#include "Rig.h"

/// Releases a COM object when it goes out of scope or is replaced.
template <class T> class Com {
public:
    Com() = default;
    ~Com() { reset(); }
    Com(const Com &) = delete;
    Com &operator=(const Com &) = delete;
    void reset() { if (p) p->Release(); p = nullptr; }
    T **put() { reset(); return &p; }
    T *get() const { return p; }
    T *operator->() const { return p; }
    explicit operator bool() const { return p != nullptr; }
private:
    T *p = nullptr;
};

class CatRenderer {
public:
    /// Size of the drawing area and where the cat stands in it, in local units.
    static constexpr double canvasWidth = 220, canvasHeight = 180, originX = 110, originY = 36;

    std::wstring adapter;      // the graphics chip in use
    double milliseconds = 0;   // smoothed time to draw a frame and fetch it

    /// Sets up the graphics chip, or Windows' own software renderer if there is none.
    /// Also called again after the driver has been updated or restarted.
    bool start() {
        target.reset(); targetView.reset(); targetInput.reset(); output.reset(); outputView.reset(); staging.reset();
        width = height = innerWidth = innerHeight = 0;
        const D3D_FEATURE_LEVEL levels[] = {D3D_FEATURE_LEVEL_11_0, D3D_FEATURE_LEVEL_10_1, D3D_FEATURE_LEVEL_10_0};
        HRESULT h = E_FAIL;
        for (D3D_DRIVER_TYPE type : {D3D_DRIVER_TYPE_HARDWARE, D3D_DRIVER_TYPE_WARP}) {
            h = D3D11CreateDevice(nullptr, type, nullptr, D3D11_CREATE_DEVICE_SINGLETHREADED, levels, 3, D3D11_SDK_VERSION, device.put(), nullptr, context.put());
            if (SUCCEEDED(h)) break;
        }
        if (FAILED(h)) return false;
        adapter = adapterName();

        const Resource cv(CAT_VERTEX), cp(CAT_PIXEL), sv(STRETCH_VERTEX), sp(STRETCH_PIXEL);
        if (FAILED(device->CreateVertexShader(cv.data, cv.size, nullptr, catVertex.put()))
            || FAILED(device->CreatePixelShader(cp.data, cp.size, nullptr, catPixel.put()))
            || FAILED(device->CreateVertexShader(sv.data, sv.size, nullptr, stretchVertex.put()))
            || FAILED(device->CreatePixelShader(sp.data, sp.size, nullptr, stretchPixel.put()))) return false;

        D3D11_BUFFER_DESC b = {};
        b.ByteWidth = uniformCount * sizeof(Float4);
        b.Usage = D3D11_USAGE_DYNAMIC;
        b.BindFlags = D3D11_BIND_CONSTANT_BUFFER;
        b.CPUAccessFlags = D3D11_CPU_ACCESS_WRITE;
        if (FAILED(device->CreateBuffer(&b, nullptr, uniforms.put()))) return false;

        D3D11_RASTERIZER_DESC r = {};
        r.FillMode = D3D11_FILL_SOLID;
        r.CullMode = D3D11_CULL_NONE;
        r.DepthClipEnable = TRUE;
        D3D11_SAMPLER_DESC s = {};
        s.Filter = D3D11_FILTER_MIN_MAG_MIP_LINEAR;
        s.AddressU = s.AddressV = s.AddressW = D3D11_TEXTURE_ADDRESS_WRAP;
        s.MaxLOD = D3D11_FLOAT32_MAX;
        D3D11_SAMPLER_DESC edge = s;
        edge.AddressU = edge.AddressV = edge.AddressW = D3D11_TEXTURE_ADDRESS_CLAMP;
        return SUCCEEDED(device->CreateRasterizerState(&r, raster.put())) && SUCCEEDED(device->CreateSamplerState(&s, repeat.put()))
            && SUCCEEDED(device->CreateSamplerState(&edge, clamp.put())) && makeNoise();
    }

    /// Draws a frame of `w` by `h` pixels, `zoom` pixels per local unit, with the cat standing at `ground`
    /// (measured from the bottom left). Writes premultiplied BGRA, top row first.
    /// `quality` caps the detail that is really drawn; anything larger is enlarged from that.
    bool draw(const Figure &fig, const std::vector<Particle> &particles, const Coat &coat, double zoom, Point ground,
              int w, int h, uint8_t *pixels, int stride, double quality = 2.4) {
        if (!device) return false;
        const auto began = std::chrono::steady_clock::now();
        const double k = std::min(1.0, quality / zoom);
        const int iw = std::max(1, int(std::ceil(w * k))), ih = std::max(1, int(std::ceil(h * k)));
        if (!resize(w, h, iw, ih)) return false;

        Rig rig(fig, particles, coat, zoom * k, {ground.x * k, ground.y * k}, iw, ih);
        if (rig.data.size() + 1 != uniformCount) return false;
        rig.data.push_back({tile, float(1.0 / w), float(1.0 / h), 0});
        D3D11_MAPPED_SUBRESOURCE m;
        if (FAILED(context->Map(uniforms.get(), 0, D3D11_MAP_WRITE_DISCARD, 0, &m))) return false;
        std::memcpy(m.pData, rig.data.data(), uniformCount * sizeof(Float4));
        context->Unmap(uniforms.get(), 0);

        context->ClearState();
        ID3D11Buffer *u = uniforms.get();
        context->VSSetConstantBuffers(0, 1, &u);
        context->PSSetConstantBuffers(0, 1, &u);
        context->RSSetState(raster.get());
        const float nothing[4] = {};
        context->ClearRenderTargetView(targetView.get(), nothing);
        pass(targetView.get(), iw, ih, catVertex.get(), catPixel.get(), repeat.get(), 0, noise.get());
        context->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLESTRIP);
        context->DrawInstanced(4, UINT(std::ceil(iw / tile) * std::ceil(ih / tile)), 0, 0);
        ID3D11Texture2D *finished = target.get();
        if (output) {
            pass(outputView.get(), w, h, stretchVertex.get(), stretchPixel.get(), clamp.get(), 1, targetInput.get());
            context->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
            context->Draw(3, 0);
            finished = output.get();
        }
        context->CopyResource(staging.get(), finished);
        // Waits for the picture, and fails if the graphics driver went away.
        if (FAILED(context->Map(staging.get(), 0, D3D11_MAP_READ, 0, &m))) return false;
        for (int y = 0; y < h; y++) std::memcpy(pixels + size_t(y) * stride, static_cast<uint8_t *>(m.pData) + size_t(y) * m.RowPitch, size_t(w) * 4);
        context->Unmap(staging.get(), 0);
        const double took = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - began).count();
        milliseconds = milliseconds == 0 ? took : milliseconds + (took - milliseconds) * 0.05;
        return true;
    }

private:
    static constexpr float tile = 12;               // pixels
    static constexpr size_t uniformCount = 77;      // float4s in `cbuffer Cat`

    Com<ID3D11Device> device;
    Com<ID3D11DeviceContext> context;
    Com<ID3D11VertexShader> catVertex, stretchVertex;
    Com<ID3D11PixelShader> catPixel, stretchPixel;
    Com<ID3D11Buffer> uniforms;
    Com<ID3D11RasterizerState> raster;
    Com<ID3D11SamplerState> repeat, clamp;
    Com<ID3D11ShaderResourceView> noise, targetInput;
    Com<ID3D11Texture2D> target, output, staging;
    Com<ID3D11RenderTargetView> targetView, outputView;
    int width = 0, height = 0, innerWidth = 0, innerHeight = 0;

    void pass(ID3D11RenderTargetView *to, int w, int h, ID3D11VertexShader *vs, ID3D11PixelShader *ps, ID3D11SamplerState *sampler, UINT slot, ID3D11ShaderResourceView *input) {
        const D3D11_VIEWPORT port = {0, 0, float(w), float(h), 0, 1};
        context->RSSetViewports(1, &port);
        context->OMSetRenderTargets(1, &to, nullptr);
        context->VSSetShader(vs, nullptr, 0);
        context->PSSetShader(ps, nullptr, 0);
        context->PSSetSamplers(0, 1, &sampler);
        context->PSSetShaderResources(slot, 1, &input);
    }

    bool resize(int w, int h, int iw, int ih) {
        if (w == width && h == height && iw == innerWidth && ih == innerHeight) return true;
        target.reset(); targetView.reset(); targetInput.reset(); output.reset(); outputView.reset(); staging.reset();
        width = 0;
        D3D11_TEXTURE2D_DESC d = {};
        d.Width = iw; d.Height = ih; d.MipLevels = 1; d.ArraySize = 1;
        d.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
        d.SampleDesc.Count = 1;
        d.BindFlags = D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE;
        if (FAILED(device->CreateTexture2D(&d, nullptr, target.put())) || FAILED(device->CreateRenderTargetView(target.get(), nullptr, targetView.put()))) return false;
        if (iw != w || ih != h) {
            if (FAILED(device->CreateShaderResourceView(target.get(), nullptr, targetInput.put()))) return false;
            d.Width = w; d.Height = h; d.BindFlags = D3D11_BIND_RENDER_TARGET;
            if (FAILED(device->CreateTexture2D(&d, nullptr, output.put())) || FAILED(device->CreateRenderTargetView(output.get(), nullptr, outputView.put()))) return false;
        }
        d.Width = w; d.Height = h; d.BindFlags = 0;
        d.Usage = D3D11_USAGE_STAGING;
        d.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
        if (FAILED(device->CreateTexture2D(&d, nullptr, staging.put()))) return false;
        width = w; height = h; innerWidth = iw; innerHeight = ih;
        return true;
    }

    /// The random lattice behind the fur, the same one the Mac version uses.
    bool makeNoise() {
        std::vector<uint8_t> cells(64 * 64 * 64);
        auto fraction = [](float v) { return v - std::floor(v); };
        for (int z = 0; z < 64; z++) for (int y = 0; y < 64; y++) for (int x = 0; x < 64; x++) {
            auto side = [&](int i) { return fraction(float((i + 32) % 64 - 32) * 0.3183099f + 0.1f) * 17.0f; };
            const float a = side(x), b = side(y), c = side(z);
            cells[size_t(z) * 4096 + size_t(y) * 64 + x] = uint8_t(std::lround(fraction(a * b * c * (a + b + c)) * 255));
        }
        D3D11_TEXTURE3D_DESC d = {64, 64, 64, 1, DXGI_FORMAT_R8_UNORM, D3D11_USAGE_IMMUTABLE, D3D11_BIND_SHADER_RESOURCE, 0, 0};
        const D3D11_SUBRESOURCE_DATA data = {cells.data(), 64, 4096};
        Com<ID3D11Texture3D> texture;
        return SUCCEEDED(device->CreateTexture3D(&d, &data, texture.put())) && SUCCEEDED(device->CreateShaderResourceView(texture.get(), nullptr, noise.put()));
    }

    std::wstring adapterName() const {
        Com<IDXGIDevice> dxgi;
        Com<IDXGIAdapter> chip;
        DXGI_ADAPTER_DESC d;
        if (FAILED(device->QueryInterface(__uuidof(IDXGIDevice), reinterpret_cast<void **>(dxgi.put()))) || FAILED(dxgi->GetAdapter(chip.put())) || FAILED(chip->GetDesc(&d))) return L"unknown";
        return d.Description;
    }
};
