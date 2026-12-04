#include <hyprland/src/Compositor.hpp>
#include <hyprland/src/animation/WorkspaceAnimationController.hpp>
#include <hyprland/src/config/ConfigValue.hpp>
#include <hyprland/src/desktop/state/FocusState.hpp>
#include <hyprland/src/desktop/state/LayerState.hpp>
#include <hyprland/src/desktop/state/WindowState.hpp>
#include <hyprland/src/desktop/view/LayerSurface.hpp>
#include <hyprland/src/desktop/view/window/Window.hpp>
#include <hyprland/src/event/EventBus.hpp>
#include <hyprland/src/managers/input/InputManager.hpp>
#include <hyprland/src/managers/input/trackpad/TrackpadGestures.hpp>
#include <hyprland/src/managers/input/trackpad/gestures/ITrackpadGesture.hpp>
#include <hyprland/src/output/Monitor.hpp>
#include <hyprland/src/plugins/PluginAPI.hpp>
#include <hyprland/src/render/Renderer.hpp>
#include <hyprland/src/state/WorkspaceState.hpp>
#include <hyprland/src/workspace/HLWorkspace.hpp>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <format>
#include <memory>
#include <string>
#include <string_view>
#include <vector>

namespace {

    HANDLE g_pHandle = nullptr;

    struct SConfigCache {
        CConfigValue<Config::INTEGER> swipeDist{"gestures:workspace_swipe_distance"};
        CConfigValue<Config::INTEGER> swipeInvert{"gestures:workspace_swipe_invert"};
        CConfigValue<Config::INTEGER> minSpeedToForce{"gestures:workspace_swipe_min_speed_to_force"};
        CConfigValue<Config::FLOAT>   cancelRatio{"gestures:workspace_swipe_cancel_ratio"};
        CConfigValue<Config::INTEGER> swipeForever{"gestures:workspace_swipe_forever"};
        CConfigValue<Config::INTEGER> gapsWorkspaces{"general:gaps_workspaces"};
    };

    std::unique_ptr<SConfigCache> g_cfg;
    CHyprSignalListener           g_reloadListener;
    std::vector<PHLWORKSPACEREF>  g_animatingOut;

    bool isVicinaeOpen() {
        if (!Desktop::layerState())
            return false;
        for (const auto& layer : Desktop::layerState()->layers()) {
            if (layer && layer->mapped() && layer->m_namespace == "vicinae")
                return true;
        }
        return false;
    }

    int64_t workspaceSortKey(const PHLWORKSPACE& ws) {
        if (!ws)
            return 0;
        if (const auto id = ws->numberedID(); id.has_value())
            return static_cast<int64_t>(*id);
        return 0;
    }

    void resetWorkspaceVisual(const PHLWORKSPACE& ws, bool clearForceRendering) {
        if (!ws)
            return;
        if (ws->m_renderOffset) {
            ws->m_renderOffset->setCallbackOnEnd(nullptr);
            ws->m_renderOffset->setValueAndWarp(Vector2D{0.0, 0.0});
        }
        if (ws->m_alpha) {
            ws->m_alpha->setCallbackOnEnd(nullptr);
            ws->m_alpha->setValueAndWarp(1.0F);
        }
        if (clearForceRendering)
            ws->m_forceRendering = false;
        ws->updateWindowDecos();
    }

    void trackAnimatingOut(const PHLWORKSPACE& ws) {
        if (!ws)
            return;
        for (const auto& ref : g_animatingOut) {
            if (auto locked = ref.lock(); locked == ws)
                return;
        }
        g_animatingOut.emplace_back(ws);
    }

    void cleanupAnimatingOut(const PHLMONITOR& monToDamage = nullptr) {
        for (const auto& ref : g_animatingOut) {
            if (auto ws = ref.lock()) {
                const bool isActive = ws->visible();
                resetWorkspaceVisual(ws, !isActive);
                if (auto m = ws->m_monitor.lock())
                    g_pHyprRenderer->damageMonitor(m);
            }
        }
        g_animatingOut.clear();
        if (monToDamage && g_pHyprRenderer)
            g_pHyprRenderer->damageMonitor(monToDamage);
    }

    std::vector<PHLWORKSPACE> getMonitorNormalWorkspaces(const PHLMONITOR& mon) {
        std::vector<PHLWORKSPACE> result;
        if (!mon || !State::Workspace::state())
            return result;

        for (const auto& ws : State::Workspace::state()->workspacesCopy()) {
            if (!ws)
                continue;
            if (ws->type() != Workspace::eWorkspaceType::NORMAL)
                continue;
            if (ws->monitorID() != mon->m_id)
                continue;
            if (!ws->numberedID().has_value())
                continue;
            result.push_back(ws);
        }

        std::sort(result.begin(), result.end(), [](const PHLWORKSPACE& a, const PHLWORKSPACE& b) {
            return workspaceSortKey(a) < workspaceSortKey(b);
        });
        return result;
    }

    std::vector<PHLWINDOW> getMonitorOpenWindows(const PHLMONITOR& mon) {
        std::vector<PHLWINDOW> result;
        if (!mon || !Desktop::windowState())
            return result;

        for (const auto& w : Desktop::windowState()->windows()) {
            if (!w || !w->mapped() || !w->m_workspace)
                continue;
            if (w->m_workspace->type() != Workspace::eWorkspaceType::NORMAL)
                continue;
            if (w->m_workspace->monitorID() != mon->m_id)
                continue;
            result.push_back(w);
        }

        std::sort(result.begin(), result.end(), [](const PHLWINDOW& a, const PHLWINDOW& b) {
            const auto wa = workspaceSortKey(a->m_workspace);
            const auto wb = workspaceSortKey(b->m_workspace);
            if (wa != wb)
                return wa < wb;

            const auto ba = a->logicalBox();
            const auto bb = b->logicalBox();
            const double ax = ba ? ba->x : 0.0;
            const double bx = bb ? bb->x : 0.0;
            if (ax != bx)
                return ax < bx;

            const double ay = ba ? ba->y : 0.0;
            const double by = bb ? bb->y : 0.0;
            if (ay != by)
                return ay < by;

            return reinterpret_cast<uintptr_t>(a.get()) < reinterpret_cast<uintptr_t>(b.get());
        });

        return result;
    }

    enum class eSwipeMode : uint8_t {
        ALL_WORKSPACES = 0, // 4-finger: all persistent workspaces 1..10, wrapping 10 <-> 1
        OPEN_WINDOWS   = 1, // 3-finger: open windows across workspaces (and within workspace), wrapping cleanly
    };

    struct STarget {
        PHLWORKSPACE workspace;
        PHLWINDOW    window; // non-null in OPEN_WINDOWS mode
    };

    class CLoopSwipeGesture final : public ITrackpadGesture {
      public:
        explicit CLoopSwipeGesture(eSwipeMode mode) : m_mode(mode) {}

        ~CLoopSwipeGesture() override {
            abortVisuals();
        }

        bool isDirectionSensitive() override {
            return true;
        }

        void begin(const STrackpadGestureBegin& e) override {
            ITrackpadGesture::begin(e);
            abortVisuals();

            if (!g_cfg || !Desktop::focusState() || !g_pHyprRenderer)
                return;

            if (m_mode == eSwipeMode::OPEN_WINDOWS && isVicinaeOpen())
                return;

            auto mon = Desktop::focusState()->monitor();
            if (!mon || !mon->m_activeWorkspace)
                return;

            // Leave special workspaces alone
            if (mon->m_activeSpecialWorkspace)
                return;

            if (mon->m_activeWorkspace->type() != Workspace::eWorkspaceType::NORMAL)
                return;

            cleanupAnimatingOut(mon);

            m_monitor      = mon;
            m_origin       = mon->m_activeWorkspace;
            m_originWindow = Desktop::focusState()->window();
            m_neighbor.reset();
            m_neighborWindow.reset();
            m_delta               = 0.0;
            m_emaVel              = 0.0;
            m_didContinuousCommit = false;
            m_active              = true;

            refreshTargets(mon);

            if (auto origin = m_origin.lock()) {
                origin->m_forceRendering = true;
                if (origin->m_renderOffset) {
                    origin->m_renderOffset->setCallbackOnEnd(nullptr);
                    origin->m_renderOffset->setValueAndWarp(Vector2D{0.0, 0.0});
                }
                if (origin->m_alpha) {
                    origin->m_alpha->setCallbackOnEnd(nullptr);
                    origin->m_alpha->setValueAndWarp(1.0F);
                }
            }

            if (e.swipe)
                applyDelta(e.swipe->delta.x);
        }

        void update(const STrackpadGestureUpdate& e) override {
            if (!m_active || !e.swipe)
                return;
            applyDelta(e.swipe->delta.x);
        }

        void end(const STrackpadGestureEnd& e) override {
            if (!m_active)
                return;

            const bool cancelled = (e.swipe && e.swipe->cancelled);
            finishGesture(cancelled);
        }

      private:
        double swipeDistance() const {
            const double d = g_cfg ? static_cast<double>(*g_cfg->swipeDist) : 400.0;
            return std::max(50.0, d);
        }

        double slideWidth(const PHLMONITOR& mon) const {
            const double gap = g_cfg ? static_cast<double>(*g_cfg->gapsWorkspaces) : 0.0;
            return std::max(1.0, mon->m_size.x + gap);
        }

        void refreshTargets(const PHLMONITOR& mon) {
            m_cachedWorkspaces.clear();
            m_cachedWindows.clear();
            if (!mon)
                return;
            if (m_mode == eSwipeMode::ALL_WORKSPACES) {
                for (const auto& ws : getMonitorNormalWorkspaces(mon))
                    m_cachedWorkspaces.emplace_back(ws);
            } else {
                for (const auto& w : getMonitorOpenWindows(mon))
                    m_cachedWindows.emplace_back(w);
            }
        }

        STarget resolveTarget(const PHLMONITOR& mon, const PHLWORKSPACE& origin, int dir) const {
            STarget out{};
            if (!mon || !origin || dir == 0)
                return out;

            if (m_mode == eSwipeMode::ALL_WORKSPACES) {
                std::vector<PHLWORKSPACE> wss;
                wss.reserve(m_cachedWorkspaces.size());
                for (const auto& ref : m_cachedWorkspaces) {
                    if (auto ws = ref.lock())
                        wss.push_back(ws);
                }
                if (wss.size() < 2)
                    return out;

                size_t idx = 0;
                bool   found = false;
                for (size_t i = 0; i < wss.size(); ++i) {
                    if (wss[i] == origin) {
                        idx   = i;
                        found = true;
                        break;
                    }
                }

                if (!found) {
                    const int64_t curId = workspaceSortKey(origin);
                    if (dir > 0) {
                        for (const auto& ws : wss) {
                            if (workspaceSortKey(ws) > curId) {
                                out.workspace = ws;
                                return out;
                            }
                        }
                        out.workspace = wss.front();
                    } else {
                        for (auto it = wss.rbegin(); it != wss.rend(); ++it) {
                            if (workspaceSortKey(*it) < curId) {
                                out.workspace = *it;
                                return out;
                            }
                        }
                        out.workspace = wss.back();
                    }
                    return out;
                }

                const size_t n       = wss.size();
                const size_t nextIdx = (idx + n + static_cast<size_t>(dir > 0 ? 1 : -1)) % n;
                if (wss[nextIdx] != origin)
                    out.workspace = wss[nextIdx];
                return out;
            }

            // OPEN_WINDOWS mode: circular list of all open windows on this monitor (cached on begin)
            std::vector<PHLWINDOW> wins;
            wins.reserve(m_cachedWindows.size());
            for (const auto& ref : m_cachedWindows) {
                if (auto w = ref.lock(); w && w->mapped() && w->m_workspace)
                    wins.push_back(w);
            }
            if (wins.empty())
                return out;

            auto curWin = m_originWindow.lock();
            if (!curWin || !curWin->mapped() || curWin->m_workspace != origin)
                curWin = Desktop::focusState()->window();

            size_t curIdx = 0;
            bool   found  = false;
            if (curWin) {
                for (size_t i = 0; i < wins.size(); ++i) {
                    if (wins[i] == curWin) {
                        curIdx = i;
                        found  = true;
                        break;
                    }
                }
            }

            if (!found) {
                // Started from an empty workspace: pick nearest occupied workspace in swipe direction
                const int64_t curWsId = workspaceSortKey(origin);
                if (dir > 0) {
                    for (const auto& w : wins) {
                        if (workspaceSortKey(w->m_workspace) > curWsId) {
                            out.window    = w;
                            out.workspace = w->m_workspace;
                            return out;
                        }
                    }
                    out.window    = wins.front();
                    out.workspace = out.window->m_workspace;
                } else {
                    for (auto it = wins.rbegin(); it != wins.rend(); ++it) {
                        if (workspaceSortKey((*it)->m_workspace) < curWsId) {
                            out.window    = *it;
                            out.workspace = (*it)->m_workspace;
                            return out;
                        }
                    }
                    out.window    = wins.back();
                    out.workspace = out.window->m_workspace;
                }
                return out;
            }

            if (wins.size() < 2)
                return out;

            const size_t n       = wins.size();
            const size_t nextIdx = (curIdx + n + static_cast<size_t>(dir > 0 ? 1 : -1)) % n;
            out.window           = wins[nextIdx];
            out.workspace        = out.window->m_workspace;
            return out;
        }

        void releaseNeighbor(const PHLWORKSPACE& keepWs = nullptr) {
            auto prev = m_neighbor.lock();
            if (prev && prev != keepWs) {
                const bool isOrigin = (prev == m_origin.lock());
                resetWorkspaceVisual(prev, !isOrigin && !prev->visible());
            }
            if (!keepWs || prev != keepWs) {
                m_neighbor.reset();
                m_neighborWindow.reset();
            }
        }

        void focusWindowIfNeeded(const PHLWINDOW& win, bool sameWorkspace = false) {
            if (!win || !win->mapped())
                return;
            Desktop::focusState()->fullWindowFocus(win, Desktop::FOCUS_REASON_KEYBIND, nullptr, sameWorkspace);
            if (Desktop::windowState())
                Desktop::windowState()->raise(win);
        }

        void commitContinuousSegment(const PHLMONITOR& mon, const PHLWORKSPACE& origin, const STarget& target, int dir) {
            const double dist = swipeDistance();
            m_didContinuousCommit = true;

            if (target.workspace == origin) {
                // Same-workspace open-window step
                focusWindowIfNeeded(target.window, true);
                m_originWindow = target.window;
                m_delta -= static_cast<double>(dir) * dist;
                return;
            }

            // Different workspace: commit cleanly and reset offsets so finger tracking continues seamlessly
            resetWorkspaceVisual(origin, true);
            releaseNeighbor(target.workspace);

            mon->changeWorkspace(target.workspace, false, true, false);
            target.workspace->ready();

            // Cancel default slide animation started by changeWorkspace so fingers keep 1:1 control
            resetWorkspaceVisual(origin, true);
            resetWorkspaceVisual(target.workspace, false);
            target.workspace->m_forceRendering = true;

            if (m_mode == eSwipeMode::OPEN_WINDOWS && target.window) {
                focusWindowIfNeeded(target.window);
                m_originWindow = target.window;
            } else {
                if (g_pInputManager)
                    g_pInputManager->refocus();
                m_originWindow = Desktop::focusState()->window();
            }

            m_origin = target.workspace;
            m_neighbor.reset();
            m_neighborWindow.reset();
            m_delta -= static_cast<double>(dir) * dist;
            refreshTargets(mon);

            g_pHyprRenderer->damageMonitor(mon);
        }

        void applyDelta(double rawDx) {
            auto mon    = m_monitor.lock();
            auto origin = m_origin.lock();
            if (!mon || !origin) {
                abortVisuals();
                return;
            }

            const bool   invert = !g_cfg || (*g_cfg->swipeInvert != 0);
            const double step   = (invert ? -rawDx : rawDx) * static_cast<double>(m_scale);

            m_delta += step;
            m_emaVel = m_emaVel * 0.6 + step * 0.4;

            const double dist    = swipeDistance();
            const bool   forever = g_cfg && (*g_cfg->swipeForever != 0);

            // Handle continuous multi-step scrubbing if finger crosses >= 1 full swipe distance
            int guard = 0;
            while (forever && std::abs(m_delta) >= dist && guard < 16) {
                const int dir    = (m_delta > 0.0) ? 1 : -1;
                auto      target = resolveTarget(mon, origin, dir);
                if (!target.workspace)
                    break;

                commitContinuousSegment(mon, origin, target, dir);
                origin = m_origin.lock();
                if (!origin) {
                    abortVisuals();
                    return;
                }
                ++guard;
            }

            if (std::abs(m_delta) < 1e-3) {
                releaseNeighbor();
                if (origin->m_renderOffset)
                    origin->m_renderOffset->setValueAndWarp(Vector2D{0.0, 0.0});
                origin->updateWindowDecos();
                g_pHyprRenderer->damageMonitor(mon);
                return;
            }

            const int dir    = (m_delta > 0.0) ? 1 : -1;
            auto      target = resolveTarget(mon, origin, dir);

            if (!target.workspace) {
                releaseNeighbor();
                if (origin->m_renderOffset)
                    origin->m_renderOffset->setValueAndWarp(Vector2D{0.0, 0.0});
                g_pHyprRenderer->damageMonitor(mon);
                return;
            }

            // Same-workspace window switch (tiled/overlapping windows on one workspace):
            // keep current workspace anchored until commit/step.
            if (target.workspace == origin) {
                releaseNeighbor();
                m_neighborWindow = target.window;
                if (origin->m_renderOffset)
                    origin->m_renderOffset->setValueAndWarp(Vector2D{0.0, 0.0});
                g_pHyprRenderer->damageMonitor(mon);
                return;
            }

            // Cross-workspace 1:1 gradual finger-tracked slide!
            const bool neighborChanged = (m_neighbor.lock() != target.workspace);
            if (neighborChanged) {
                releaseNeighbor(target.workspace);
                m_neighbor       = target.workspace;
                m_neighborWindow = target.window;

                target.workspace->m_forceRendering = true;
                if (target.workspace->m_alpha) {
                    target.workspace->m_alpha->setCallbackOnEnd(nullptr);
                    target.workspace->m_alpha->setValueAndWarp(1.0F);
                }
            } else {
                m_neighborWindow = target.window;
            }

            const double width    = slideWidth(mon);
            const double progress = std::clamp(m_delta / dist, -1.0, 1.0);
            const double originX  = -progress * width;
            const double targetX  = (dir > 0) ? (originX + width) : (originX - width);

            if (origin->m_renderOffset) {
                origin->m_renderOffset->setCallbackOnEnd(nullptr);
                origin->m_renderOffset->setValueAndWarp(Vector2D{originX, 0.0});
            }
            if (target.workspace->m_renderOffset) {
                target.workspace->m_renderOffset->setCallbackOnEnd(nullptr);
                target.workspace->m_renderOffset->setValueAndWarp(Vector2D{targetX, 0.0});
            }

            if (neighborChanged) {
                origin->updateWindowDecos();
                target.workspace->updateWindowDecos();
            }
            g_pHyprRenderer->damageMonitor(mon);
        }

        void finishGesture(bool cancelled) {
            m_active = false;

            auto mon    = m_monitor.lock();
            auto origin = m_origin.lock();
            auto neigh  = m_neighbor.lock();
            auto nWin   = m_neighborWindow.lock();

            m_monitor.reset();
            m_origin.reset();
            m_originWindow.reset();
            m_neighbor.reset();
            m_neighborWindow.reset();

            if (!mon || !origin) {
                if (origin)
                    resetWorkspaceVisual(origin, !origin->visible());
                if (neigh)
                    resetWorkspaceVisual(neigh, !neigh->visible());
                return;
            }

            const double dist          = swipeDistance();
            const double cancelRatio   = g_cfg ? static_cast<double>(*g_cfg->cancelRatio) : 0.3;
            const double minSpeed      = g_cfg ? static_cast<double>(*g_cfg->minSpeedToForce) : 20.0;
            const double absDelta      = std::abs(m_delta);
            const bool   swipingLeft   = (m_delta > 0.0);
            const bool   velAligned    = (swipingLeft && m_emaVel > 0.0) || (!swipingLeft && m_emaVel < 0.0);
            const bool   forcedBySpeed = velAligned && (std::abs(m_emaVel) >= minSpeed) && (absDelta >= 8.0);
            const bool   pastThreshold = (absDelta >= dist * cancelRatio);

            // Case 1: Same-workspace open window switch (no neighbor workspace)
            if (!neigh) {
                origin->m_forceRendering = false;
                if (origin->m_renderOffset)
                    origin->m_renderOffset->setValueAndWarp(Vector2D{0.0, 0.0});

                const double sameWsMin = m_didContinuousCommit ? (dist * cancelRatio) : 15.0;
                if (!cancelled && m_mode == eSwipeMode::OPEN_WINDOWS && nWin && (absDelta >= sameWsMin || forcedBySpeed))
                    focusWindowIfNeeded(nWin, true);

                g_pHyprRenderer->damageMonitor(mon);
                return;
            }

            const double   width     = slideWidth(mon);
            const Vector2D originCur = origin->m_renderOffset ? origin->m_renderOffset->value() : Vector2D{0.0, 0.0};
            const Vector2D neighCur  = neigh->m_renderOffset ? neigh->m_renderOffset->value() : Vector2D{0.0, 0.0};
            const bool     commit    = !cancelled && (pastThreshold || forcedBySpeed);

            if (commit) {
                // Switch active workspace and emit normal Hyprland events (updates top bar, VRR, etc.)
                mon->changeWorkspace(neigh, false, true, false);
                neigh->ready();

                // Glide outgoing workspace smoothly from exact finger position off-screen in swipe direction
                Animation::Workspace::startAnimation(origin, Animation::Workspace::ANIMATION_TYPE_OUT, swipingLeft, false);
                origin->m_forceRendering = true;
                if (origin->m_alpha) {
                    origin->m_alpha->setCallbackOnEnd(nullptr);
                    origin->m_alpha->setValueAndWarp(1.0F);
                }
                if (origin->m_renderOffset) {
                    const Vector2D outGoal{swipingLeft ? -width : width, 0.0};
                    origin->m_renderOffset->setCallbackOnEnd(nullptr);
                    origin->m_renderOffset->setValueAndWarp(originCur);
                    *origin->m_renderOffset = outGoal;
                    if (origin->m_renderOffset->isBeingAnimated()) {
                        trackAnimatingOut(origin);
                        origin->m_renderOffset->setCallbackOnEnd([w = PHLWORKSPACEREF{origin}](auto) {
                            if (auto locked = w.lock()) {
                                locked->m_forceRendering = false;
                                if (locked->m_renderOffset)
                                    locked->m_renderOffset->setValueAndWarp(Vector2D{0.0, 0.0});
                                locked->updateWindowDecos();
                                if (auto m = locked->m_monitor.lock())
                                    g_pHyprRenderer->damageMonitor(m);
                            }
                        });
                    } else {
                        origin->m_forceRendering = false;
                        origin->m_renderOffset->setValueAndWarp(Vector2D{0.0, 0.0});
                    }
                } else {
                    origin->m_forceRendering = false;
                }

                // Glide incoming workspace smoothly from exact finger position to center {0, 0}
                Animation::Workspace::startAnimation(neigh, Animation::Workspace::ANIMATION_TYPE_IN, swipingLeft, false);
                neigh->m_forceRendering = false;
                if (neigh->m_alpha) {
                    neigh->m_alpha->setCallbackOnEnd(nullptr);
                    neigh->m_alpha->setValueAndWarp(1.0F);
                }
                if (neigh->m_renderOffset) {
                    neigh->m_renderOffset->setCallbackOnEnd(nullptr);
                    neigh->m_renderOffset->setValueAndWarp(neighCur);
                    *neigh->m_renderOffset = Vector2D{0.0, 0.0};
                }

                if (m_mode == eSwipeMode::OPEN_WINDOWS && nWin)
                    focusWindowIfNeeded(nWin);
                else if (g_pInputManager)
                    g_pInputManager->refocus();

                if (g_pInputManager)
                    g_pInputManager->unconstrainMouse();

                g_pHyprRenderer->damageMonitor(mon);
                return;
            }

            // Cancel: glide origin smoothly back to {0, 0} and neighbor smoothly back off-screen
            Animation::Workspace::startAnimation(origin, Animation::Workspace::ANIMATION_TYPE_IN, !swipingLeft, false);
            origin->m_forceRendering = false;
            if (origin->m_alpha) {
                origin->m_alpha->setCallbackOnEnd(nullptr);
                origin->m_alpha->setValueAndWarp(1.0F);
            }
            if (origin->m_renderOffset) {
                origin->m_renderOffset->setCallbackOnEnd(nullptr);
                origin->m_renderOffset->setValueAndWarp(originCur);
                *origin->m_renderOffset = Vector2D{0.0, 0.0};
            }

            Animation::Workspace::startAnimation(neigh, Animation::Workspace::ANIMATION_TYPE_OUT, !swipingLeft, false);
            neigh->m_forceRendering = true;
            if (neigh->m_alpha) {
                neigh->m_alpha->setCallbackOnEnd(nullptr);
                neigh->m_alpha->setValueAndWarp(1.0F);
            }
            if (neigh->m_renderOffset) {
                const Vector2D backGoal{swipingLeft ? width : -width, 0.0};
                neigh->m_renderOffset->setCallbackOnEnd(nullptr);
                neigh->m_renderOffset->setValueAndWarp(neighCur);
                *neigh->m_renderOffset = backGoal;
                if (neigh->m_renderOffset->isBeingAnimated()) {
                    trackAnimatingOut(neigh);
                    neigh->m_renderOffset->setCallbackOnEnd([w = PHLWORKSPACEREF{neigh}](auto) {
                        if (auto locked = w.lock()) {
                            locked->m_forceRendering = false;
                            if (locked->m_renderOffset)
                                locked->m_renderOffset->setValueAndWarp(Vector2D{0.0, 0.0});
                            locked->updateWindowDecos();
                            if (auto m = locked->m_monitor.lock())
                                g_pHyprRenderer->damageMonitor(m);
                        }
                    });
                } else {
                    neigh->m_forceRendering = false;
                    neigh->m_renderOffset->setValueAndWarp(Vector2D{0.0, 0.0});
                }
            } else {
                neigh->m_forceRendering = false;
            }

            g_pHyprRenderer->damageMonitor(mon);
        }

        void abortVisuals() {
            m_active = false;
            if (auto origin = m_origin.lock())
                resetWorkspaceVisual(origin, !origin->visible());
            if (auto neigh = m_neighbor.lock())
                resetWorkspaceVisual(neigh, !neigh->visible());
            if (auto mon = m_monitor.lock(); mon && g_pHyprRenderer)
                g_pHyprRenderer->damageMonitor(mon);

            m_monitor.reset();
            m_origin.reset();
            m_originWindow.reset();
            m_neighbor.reset();
            m_neighborWindow.reset();
            m_cachedWorkspaces.clear();
            m_cachedWindows.clear();
            m_delta               = 0.0;
            m_emaVel              = 0.0;
            m_didContinuousCommit = false;
        }

        eSwipeMode                   m_mode = eSwipeMode::ALL_WORKSPACES;
        bool                         m_active = false;
        bool                         m_didContinuousCommit = false;
        PHLMONITORREF                m_monitor;
        PHLWORKSPACEREF              m_origin;
        PHLWINDOWREF                 m_originWindow;
        PHLWORKSPACEREF              m_neighbor;
        PHLWINDOWREF                 m_neighborWindow;
        std::vector<PHLWORKSPACEREF> m_cachedWorkspaces;
        std::vector<PHLWINDOWREF>    m_cachedWindows;
        double                       m_delta  = 0.0;
        double                       m_emaVel = 0.0;
    };

    void installGestures() {
        if (!g_pTrackpadGestures)
            return;

        // Replace Lua fallback gestures cleanly (ignore errors if not present)
        (void)g_pTrackpadGestures->removeGesture(3, TRACKPAD_GESTURE_DIR_LEFT, Input::HL_MODIFIER_NONE, 1.0F, false);
        (void)g_pTrackpadGestures->removeGesture(3, TRACKPAD_GESTURE_DIR_RIGHT, Input::HL_MODIFIER_NONE, 1.0F, false);
        (void)g_pTrackpadGestures->removeGesture(3, TRACKPAD_GESTURE_DIR_HORIZONTAL, Input::HL_MODIFIER_NONE, 1.0F, false);
        (void)g_pTrackpadGestures->removeGesture(4, TRACKPAD_GESTURE_DIR_LEFT, Input::HL_MODIFIER_NONE, 1.0F, false);
        (void)g_pTrackpadGestures->removeGesture(4, TRACKPAD_GESTURE_DIR_RIGHT, Input::HL_MODIFIER_NONE, 1.0F, false);
        (void)g_pTrackpadGestures->removeGesture(4, TRACKPAD_GESTURE_DIR_HORIZONTAL, Input::HL_MODIFIER_NONE, 1.0F, false);

        (void)g_pTrackpadGestures->addGesture(makeUnique<CLoopSwipeGesture>(eSwipeMode::OPEN_WINDOWS), 3, TRACKPAD_GESTURE_DIR_HORIZONTAL, Input::HL_MODIFIER_NONE, 1.0F, false);
        (void)g_pTrackpadGestures->addGesture(makeUnique<CLoopSwipeGesture>(eSwipeMode::ALL_WORKSPACES), 4, TRACKPAD_GESTURE_DIR_HORIZONTAL, Input::HL_MODIFIER_NONE, 1.0F, false);
    }

    void uninstallGestures() {
        cleanupAnimatingOut();
        if (!g_pTrackpadGestures)
            return;

        (void)g_pTrackpadGestures->removeGesture(3, TRACKPAD_GESTURE_DIR_HORIZONTAL, Input::HL_MODIFIER_NONE, 1.0F, false);
        (void)g_pTrackpadGestures->removeGesture(4, TRACKPAD_GESTURE_DIR_HORIZONTAL, Input::HL_MODIFIER_NONE, 1.0F, false);
    }

    // Compute the compile-time ABI hash without calling inline EXPORT
    // __hyprland_api_get_client_hash(), whose static `ver` gets STB_GNU_UNIQUE
    // linkage and can stay poisoned with an old ABI string if a stale plugin
    // ever failed to load earlier in the same Hyprland process.
    std::string buildClientAbiHash() {
        auto stripPatch = [](const char* ver) -> std::string {
            std::string_view v = ver;
            if (!v.contains('.'))
                return std::string{v};
            return std::string{v.substr(0, v.find_last_of('.'))};
        };

        return std::format("{}_aq_{}_hu_{}_hg_{}_hc_{}_hlg_{}", GIT_COMMIT_HASH,
                           stripPatch(AQUAMARINE_VERSION), stripPatch(HYPRUTILS_VERSION),
                           stripPatch(HYPRGRAPHICS_VERSION), stripPatch(HYPRCURSOR_VERSION),
                           stripPatch(HYPRLANG_VERSION));
    }

} // namespace

APICALL EXPORT std::string PLUGIN_API_VERSION() {
    return HYPRLAND_API_VERSION;
}

APICALL EXPORT PLUGIN_DESCRIPTION_INFO PLUGIN_INIT(HANDLE handle) {
    g_pHandle = handle;

    const std::string HASH        = __hyprland_api_get_hash();
    const std::string CLIENT_HASH = buildClientAbiHash();
    if (HASH != CLIENT_HASH)
        throw std::runtime_error("[neko-swipe] Hyprland ABI version mismatch (rebuild with neko-swipe-plugin build)");

    g_cfg = std::make_unique<SConfigCache>();

    installGestures();

    if (Event::bus()) {
        g_reloadListener = Event::bus()->m_events.config.reloaded.listen([] {
            installGestures();
        });
    }

    return {"neko-swipe", "1:1 finger-tracked open-window & looping workspace swipe gestures", "neko-shell", "1.0.0"};
}

APICALL EXPORT void PLUGIN_EXIT() {
    g_reloadListener.reset();
    uninstallGestures();
    g_cfg.reset();
    g_pHandle = nullptr;
}
