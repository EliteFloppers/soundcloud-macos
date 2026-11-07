using System;
using System.Globalization;
using System.Linq;
using System.Windows;
using System.Windows.Input;
using System.Windows.Media;

namespace SoundCloud.Windows;

public sealed class EqualizerCurve : FrameworkElement
{
    private static readonly string[] Labels = ["60 Hz", "150 Hz", "400 Hz", "1 kHz", "2.4 kHz", "15 kHz"];
    private readonly double[] _gains = new double[6];
    private int _selected = -1;
    private bool _dragging;
    public event EventHandler? GainsChanged;
    public double[] Gains => (double[])_gains.Clone();
    private Rect Plot => new(78, 24, Math.Max(1, ActualWidth - 112), Math.Max(1, ActualHeight - 78));

    public EqualizerCurve()
    {
        Focusable = true;
        Cursor = Cursors.Hand;
        MinHeight = 240;
        ToolTip = "Перетаскивай точки. Стрелки ← → выбирают частоту, ↑ ↓ меняют усиление.";
        AutomationPropertiesName();
    }

    private void AutomationPropertiesName() => System.Windows.Automation.AutomationProperties.SetName(this, "Кривая шестиполосного эквалайзера");

    public void SetGains(double[] gains)
    {
        EqualizerSettings.Sanitize(gains).CopyTo(_gains, 0);
        InvalidateVisual();
    }

    private Point Position(int index) => new(Plot.Left + Plot.Width * index / 5, Plot.Top + Plot.Height * (12 - _gains[index]) / 24);

    protected override void OnRender(DrawingContext dc)
    {
        base.OnRender(dc);
        dc.DrawRectangle(Brushes.Transparent, null, new Rect(RenderSize));
        var plot = Plot;
        var gridPen = new Pen(new SolidColorBrush(Color.FromRgb(53, 53, 53)), 1);
        dc.DrawLine(gridPen, new Point(plot.Left, plot.Top + plot.Height / 2), new Point(plot.Right, plot.Top + plot.Height / 2));
        Text(dc, "+12 dB", new Point(6, plot.Top - 8));
        Text(dc, "−12 dB", new Point(6, plot.Bottom - 8));
        var points = Enumerable.Range(0, 6).Select(Position).ToArray();
        for (int i = 0; i < 6; i++)
        {
            dc.DrawLine(gridPen, new Point(points[i].X, plot.Top), new Point(points[i].X, plot.Bottom));
            Text(dc, Labels[i], new Point(points[i].X - 23, plot.Bottom + 20));
        }
        var line = new StreamGeometry();
        using (var context = line.Open()) { context.BeginFigure(points[0], false, false); Curve(context, points); }
        var fill = new StreamGeometry();
        using (var context = fill.Open())
        {
            context.BeginFigure(new Point(plot.Left, plot.Bottom), true, true);
            context.LineTo(points[0], true, false);
            Curve(context, points);
            context.LineTo(new Point(plot.Right, plot.Bottom), true, false);
        }
        dc.DrawGeometry(new LinearGradientBrush(Color.FromArgb(160, 255, 85, 0), Color.FromArgb(0, 255, 85, 0), 90), null, fill);
        dc.DrawGeometry(null, new Pen(new SolidColorBrush(Color.FromRgb(255, 85, 0)), 3.5), line);
        for (int i = 0; i < 6; i++)
        {
            if (i == _selected && IsKeyboardFocusWithin)
                dc.DrawEllipse(null, new Pen(Brushes.Orange, 1.5), points[i], 10, 10);
            dc.DrawEllipse(Brushes.White, null, points[i], 4.5, 4.5);
        }
    }

    private static void Curve(StreamGeometryContext context, Point[] points)
    {
        for (int i = 1; i < points.Length; i++)
        {
            var middle = (points[i - 1].X + points[i].X) / 2;
            context.BezierTo(new Point(middle, points[i - 1].Y), new Point(middle, points[i].Y), points[i], true, false);
        }
    }

    private void Text(DrawingContext dc, string text, Point position) => dc.DrawText(new FormattedText(text,
        CultureInfo.CurrentCulture, FlowDirection.LeftToRight, new Typeface("Segoe UI"), 12,
        new SolidColorBrush(Color.FromRgb(179, 179, 179)), VisualTreeHelper.GetDpi(this).PixelsPerDip), position);

    protected override void OnMouseLeftButtonDown(MouseButtonEventArgs e)
    {
        base.OnMouseLeftButtonDown(e);
        Focus();
        var point = e.GetPosition(this);
        _selected = Math.Clamp((int)Math.Round((point.X - Plot.Left) / Plot.Width * 5), 0, 5);
        _dragging = CaptureMouse();
        ChangeFromPointer(point.Y);
        e.Handled = true;
    }

    protected override void OnMouseMove(MouseEventArgs e)
    {
        base.OnMouseMove(e);
        if (_dragging) ChangeFromPointer(e.GetPosition(this).Y);
    }

    protected override void OnMouseLeftButtonUp(MouseButtonEventArgs e)
    {
        base.OnMouseLeftButtonUp(e);
        if (_dragging) { ChangeFromPointer(e.GetPosition(this).Y); ReleaseMouseCapture(); _dragging = false; }
    }

    protected override void OnLostMouseCapture(MouseEventArgs e) { _dragging = false; base.OnLostMouseCapture(e); }
    protected override void OnGotKeyboardFocus(KeyboardFocusChangedEventArgs e) { base.OnGotKeyboardFocus(e); InvalidateVisual(); }
    protected override void OnLostKeyboardFocus(KeyboardFocusChangedEventArgs e) { base.OnLostKeyboardFocus(e); InvalidateVisual(); }

    protected override void OnKeyDown(KeyEventArgs e)
    {
        base.OnKeyDown(e);
        if (e.Key is not (Key.Left or Key.Right or Key.Up or Key.Down)) return;
        if (_selected < 0) _selected = 0;
        if (e.Key == Key.Left) _selected = Math.Max(0, _selected - 1);
        else if (e.Key == Key.Right) _selected = Math.Min(5, _selected + 1);
        else { _gains[_selected] = Math.Clamp(_gains[_selected] + (e.Key == Key.Up ? 0.5 : -0.5), -12, 12); Changed(); }
        InvalidateVisual();
        e.Handled = true;
    }

    private void ChangeFromPointer(double y)
    {
        _gains[_selected] = Math.Round(Math.Clamp(12 - (y - Plot.Top) / Plot.Height * 24, -12, 12) * 2) / 2;
        Changed();
    }

    private void Changed()
    {
        ToolTip = $"{Labels[_selected]}: {_gains[_selected]:+0.0;-0.0;0.0} dB";
        InvalidateVisual();
        GainsChanged?.Invoke(this, EventArgs.Empty);
    }
}
