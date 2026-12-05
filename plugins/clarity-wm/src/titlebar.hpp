#pragma once

#include "state.hpp"

#include <chrono>
#include <string>

namespace Clarity {

    class CClarityTitlebar : public IHyprWindowDecoration {
      public:
        explicit CClarityTitlebar(PHLWINDOW window);
        ~CClarityTitlebar() override = default;

        SDecorationPositioningInfo getPositioningInfo() override;
        void                       onPositioningReply(const SDecorationPositioningReply& reply) override;
        void                       draw(Render::CRenderContext& ctx, PHLMONITOR mon, float const& a,
                                        const Render::SWindowRenderPresentation& presentation) override;
        eDecorationType            getDecorationType() override;
        void                       updateWindow(PHLWINDOW window) override;
        void                       damageEntire() override;
        bool                       onInputOnDeco(const eInputType type, const Vector2D& coords, std::any data = {}) override;
        eDecorationLayer           getDecorationLayer() override;
        uint64_t                   getDecorationFlags() override;
        std::string                getDisplayName() override;

        void                       invalidateTitleCache();

      private:
        CBox                                  assignedBoxGlobal(const Render::SWindowRenderPresentation* presentation = nullptr) const;
        int                                   hitTestButton(const Vector2D& globalCoords) const;
        void                                  ensureTitleTexture(const std::string& title, bool active, float scale, int maxW);

        CBox                                  m_assignedBox{};
        int                                   m_hoveredBtn   = -1;
        int                                   m_pressedBtn   = -1;
        std::chrono::steady_clock::time_point m_lastClickAt{};
        Vector2D                              m_lastClickPos{};

        SP<Render::ITexture>                  m_titleTex;
        std::string                           m_cachedTitle;
        bool                                  m_cachedActive    = false;
        std::string                           m_cachedThemeMode;
        float                                 m_cachedScale     = 0.0f;
        int                                   m_cachedMaxW      = 0;
    };

    namespace Titlebar {
        bool shouldAttach(const PHLWINDOW& win);
        void syncForWindow(const PHLWINDOW& win);
        void syncAll();
        void removeAll();
        void setTheme(const std::string& mode);
        void onWindowTitleChanged(const PHLWINDOW& win);
    } // namespace Titlebar

} // namespace Clarity
