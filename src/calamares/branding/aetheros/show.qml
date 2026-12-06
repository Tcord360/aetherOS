/* AetherOS installer slideshow (Calamares slideshow API 2). */
import QtQuick 2.0;
import calamares.slideshow 1.0;

Presentation
{
    id: presentation

    function nextSlide() { presentation.goToNextSlide(); }

    Timer {
        id: advanceTimer
        interval: 9000
        running: presentation.activatedInCalamares
        repeat: true
        onTriggered: nextSlide()
    }

    Slide {
        Text {
            anchors.centerIn: parent
            width: parent.width * 0.8
            wrapMode: Text.WordWrap
            horizontalAlignment: Text.AlignHCenter
            font.pixelSize: 20
            text: "Double-click just works.<br/><br/>Windows .exe files open with Wine or Proton-GE, Android .apk files install into Waydroid, AppImages integrate into your menu, and .dmg images are opened and explained."
        }
    }
    Slide {
        Text {
            anchors.centerIn: parent
            width: parent.width * 0.8
            wrapMode: Text.WordWrap
            horizontalAlignment: Text.AlignHCenter
            font.pixelSize: 20
            text: "Liquid Glass adapts to your hardware.<br/><br/>Full refraction on a real GPU, cached glass on battery or in a VM, plain tinted panels with software rendering — switch any time with <tt>aether-glass-tuner --set</tt>."
        }
    }
    Slide {
        Text {
            anchors.centerIn: parent
            width: parent.width * 0.8
            wrapMode: Text.WordWrap
            horizontalAlignment: Text.AlignHCenter
            font.pixelSize: 20
            text: "Thousands of apps on Flathub.<br/><br/>Discover is set up with Flathub on first boot. Native Arch packages are a <tt>pacman -S</tt> away."
        }
    }

    function onActivate() { presentation.currentSlide = 0; }
    function onLeave() { }
}
