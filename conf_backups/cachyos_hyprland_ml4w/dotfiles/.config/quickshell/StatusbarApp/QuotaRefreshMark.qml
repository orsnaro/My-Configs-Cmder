import QtQuick
import qs.CustomTheme

// Canvas-drawn refresh mark (no emoji/icon font), shared by the popup refresh
// button and the quota pills' busy indicator. The animator only runs while
// `spinning` is true, so an idle or hidden mark costs no animation frames.
Item {
    id: mark

    property bool spinning: false
    // Ink color; callers on an accent-filled background pass Theme.background
    // so the mark keeps contrast while the pill is hovered/active.
    property color color: Theme.primary
    implicitWidth: 18
    implicitHeight: 18
    width: implicitWidth
    height: implicitHeight

    Behavior on color {
        ColorAnimation { duration: 500; easing.type: Easing.OutQuint }
    }
    onColorChanged: canvas.requestPaint()

    Canvas {
        id: canvas
        anchors.fill: parent
        onVisibleChanged: if (visible) requestPaint()
        Component.onCompleted: requestPaint()
        onPaint: {
            const ctx = getContext("2d")
            const w = width
            const h = height
            ctx.clearRect(0, 0, w, h)
            ctx.strokeStyle = mark.color
            ctx.lineWidth = 1.6
            ctx.lineCap = "round"
            ctx.lineJoin = "round"
            const cx = w / 2
            const cy = h / 2
            const radius = Math.min(w, h) / 2 - 3.2
            const back = 2.6
            const spread = 0.5
            function arrowArc(a0, a1) {
                ctx.beginPath()
                ctx.arc(cx, cy, radius, a0, a1)
                ctx.stroke()
                const tipX = cx + radius * Math.cos(a1)
                const tipY = cy + radius * Math.sin(a1)
                const dir = a1 + Math.PI / 2
                ctx.beginPath()
                ctx.moveTo(tipX, tipY)
                ctx.lineTo(tipX - back * Math.cos(dir - spread),
                    tipY - back * Math.sin(dir - spread))
                ctx.moveTo(tipX, tipY)
                ctx.lineTo(tipX - back * Math.cos(dir + spread),
                    tipY - back * Math.sin(dir + spread))
                ctx.stroke()
            }
            arrowArc(Math.PI * 1.08, Math.PI * 1.88)
            arrowArc(Math.PI * 0.08, Math.PI * 0.88)
        }
    }
    RotationAnimator on rotation {
        running: mark.spinning
        from: 0
        to: 360
        duration: 900
        loops: Animation.Infinite
    }
}
