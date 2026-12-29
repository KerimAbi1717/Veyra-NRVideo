// QML bridge: the built-in capture modes of the start page and the start of the capture card.
// The values themselves live in one place, veyra/engine/CaptureRecipe.h.
#include "../QmlPlayerBridge_p.h"
#include "veyra/engine/CaptureRecipe.h"
#include <cmath>
#include <format>
#include <memory>

namespace veyra::ui {
namespace {
constexpr char kSchnell[] = "schnell";
constexpr char kSchnellDeblock[] = "schnell-koernung";
// captureDeblock / captureDeblockStrength belong to the MJPEG filter. Reached by name, so a
// build without the filter simply has one mode.
bool hasDeblock(const QObject& bridge) { return bridge.metaObject()->indexOfProperty("captureDeblock") >= 0; }
} // namespace

QString QmlPlayerBridge::captureRecipeChoice() const {
    return impl_->prefString("captureRecipe") == QLatin1String(kSchnellDeblock) && hasDeblock(*this)
        ? QString::fromLatin1(kSchnellDeblock) : QString::fromLatin1(kSchnell);
}

bool QmlPlayerBridge::captureRecipeActive() const {
    return impl_->chain.mode == engine::ChainMode::List && !srTargetFollowDisplay() &&
        engine::matchesCaptureRecipe(settings()) &&
        engine::matchesCaptureRecipe(impl_->presentation, nvidiaLowLatencyAvailable());
}

QString QmlPlayerBridge::captureRecipe() const {
    if (!captureRecipeActive()) return {};
    if (!hasDeblock(*this) || !property("captureDeblock").toBool()) return QString::fromLatin1(kSchnell);
    const double strength = property("captureDeblockStrength").toDouble();
    return std::abs(strength - engine::kCaptureRecipeDeblockStrength) < 0.005
        ? QString::fromLatin1(kSchnellDeblock) : QString{};
}

bool QmlPlayerBridge::applyCaptureRecipe(const QString& id) {
    const bool deblock = id == QLatin1String(kSchnellDeblock);
    if (!deblock && id != QLatin1String(kSchnell)) return false;
    if (deblock && !hasDeblock(*this)) return false;
    auto& i = *impl_;
    if (hasDeblock(*this)) {
        if (deblock) setProperty("captureDeblockStrength", engine::kCaptureRecipeDeblockStrength);
        setProperty("captureDeblock", deblock);
    }
    bool ok = true;
    if (!captureRecipeActive()) {
        // One transaction for the whole recipe, the way a startup preset is applied: the engine
        // never sees a half-changed mode, and a refusal leaves the previous state alone.
        // The documents are 70-140 KB each: heap, not the 1 MB interface stack.
        setSrTargetFollowDisplay(false);
        auto next = engine::captureRecipe(i.facade.pendingSettings());
        const auto configuration = std::make_unique<engine::ChainConfiguration>(
            engine::ChainConfiguration::capture(engine::toChain(next), next));
        const auto disabled = disableUnavailableEffects(*configuration);
        configuration->apply(next);
        const auto order = engine::runtimeOrder(configuration->chain);
        const auto invalid = next.validate();
        ok = invalid.empty() && i.facade.applySettings(next, order);
        if (ok) {
            const auto session = std::make_unique<engine::ChainSession>(i.currentSession());
            session->active = engine::ChainMode::List;
            session->initialized[size_t(engine::ChainMode::List)] = true;
            session->originalHalfRate = false;
            session->configurations[size_t(engine::ChainMode::List)] = *configuration;
            i.session = *session;
            i.restoreConfiguration(*configuration);
            i.revalidate();
            i.options = engine::PlayerOptions::from(next, engine::runtimeOrder(i.activeRuntime()), &i.options);
            // The shell keeps some of these values as well and restores them over the session.
            const auto scope = std::make_unique<engine::PresetEntry>();
            scope->contents = engine::kPresetAllContent & ~engine::presetContentMask(engine::PresetContent::Audio);
            scope->flow.emplace();
            scope->tuning.emplace();
            i.rememberPresetPreferences(*scope, next, false);
            i.prefs[QStringLiteral("vfgFlowResolution")] = int(next.vfgFlowResolution);
            i.prefs[QStringLiteral("vfgHighFlowResolution")] = int(next.vfgHighFlowResolution);
            i.prefs[QStringLiteral("vfgPerfOptimized")] = next.vfgPerfOptimized;
        } else {
            veyra::log::error("ui-recipe", "recipe not accepted: " + (invalid.empty() ? std::string("engine") : invalid));
            emit notice(QStringLiteral("Der Modus „Schnell“ wurde nicht übernommen, die bisherigen Einstellungen bleiben."), true);
        }
        if (!disabled.isEmpty()) {
            veyra::log::warn("effect-availability", "recipe disabled: " + disabled.toStdString());
            emit notice(tr("已关闭当前硬件或包不支持的效果，参数仍保留：") + disabled, true);
        }
        auto shown = engine::captureRecipe(i.presentation);
        if (!nvidiaLowLatencyAvailable()) shown.nvidiaLowLatency = i.presentation.nvidiaLowLatency;
        if (shown != i.presentation) {
            i.presentation = shown;
            i.prefs[QStringLiteral("presentScaling")] = QStringLiteral("high");
            applyPresentation();
        }
    }
    i.prefs[QStringLiteral("captureRecipe")] = id;
    if (!i.savePrefs()) veyra::log::warn("ui-prefs", "capture recipe not saved");
    if (ok && !i.persistSession()) veyra::log::error("ui-session", utf8Of(i.facade.error()).toStdString());
    veyra::log::info("ui-recipe", std::format("id={} accepted={} active={}", id.toStdString(), ok, captureRecipeActive()));
    emit preferencesChanged();
    emit settingsChanged();
    emitChainChanged();
    return ok;
}

// The start tile. A remembered card starts as before; the first start of a new data directory
// lists the cards and continues in tickCapture -> continueFirstCapture.
void QmlPlayerBridge::startCapture() {
    auto& i = *impl_;
    if (i.captureFirstStart && i.captureBusy) return; // a second click while the card is being read
    i.captureKeepSettings = false;
    if (hasCaptureSession()) { resumeCaptureSession(); return; }
    veyra::log::info("ui-recipe", "first capture start");
    refreshCaptureDevices();
    i.captureFirstStart = true;
    emit captureChanged();
}

// After the device list (kind 0) and after the formats of the chosen card (kind 1).
void QmlPlayerBridge::continueFirstCapture(int kind) {
    auto& i = *impl_;
    const auto ask = [this](const QString& why) {
        veyra::log::info("ui-recipe", "first start needs a choice: " + why.toStdString());
        emit notice(why, true);
        openCaptureDialog();
    };
    if (kind == 0) {
        QStringList cards;
        QString known;
        for (const auto& value : captureDevices()) {
            const auto card = value.toMap();
            const auto id = card.value("id").toString();
            if (id == utf8Of(i.capturePrefs.videoPath)) known = id;
            if (!card.value("virtual").toBool() &&
                !engine::captureRecipeWebcam(wideOf(card.value("label").toString()), wideOf(id))) cards << id;
        }
        // One capture card is unmistakable; with several the user picks, and a card picked
        // earlier in the dialog stays the choice.
        if (cards.size() == 1) known = cards.front();
        if (known.isEmpty() || !cards.contains(known)) {
            ask(cards.isEmpty() ? QStringLiteral("Keine Capture-Karte gefunden. Karte anschließen und neu suchen.")
                                : QStringLiteral("Mehrere Capture-Karten gefunden. Bitte einmal auswählen."));
            return;
        }
        i.captureFirstStart = true;
        setCaptureDeviceId(known); // reads the formats unless this card is being read already
        if (!i.captureBusy) queryCapture(1, i.captureDevice);
        return;
    }
    if (kind != 1) return;
    if (i.captureFormatKey.empty()) {
        const auto* format = engine::captureRecipeFormat(i.captureFormatList);
        if (!format) { ask(QStringLiteral("Die Karte bietet kein 1080p mit 60 FPS an. Bitte ein Format auswählen.")); return; }
        setCaptureFormatKey(utf8Of(format->key));
    }
    startCaptureSession();
}

} // namespace veyra::ui
