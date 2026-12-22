//! Reusable egui property rows, section cards, and swatches for the plot editor.

use crate::model::EditorModel;
use std::ops::RangeInclusive;

/// Standard width for right-aligned property labels inside section cards.
pub const LABEL_COL_WIDTH: f32 = 74.0;
/// Width of the `ƒ` toggle joined to the right edge of each property control.
pub const EXPR_TOGGLE_WIDTH: f32 = 22.0;
/// Width of the slot that holds the `×` button at the end of a property row.
pub const CLEAR_SLOT_WIDTH: f32 = 26.0;
/// Compact width for short labels such as mapping roles (`x`, `y`, `color`).
pub const COMPACT_LABEL_WIDTH: f32 = 48.0;

pub const MUTED_LABEL: egui::Color32 = egui::Color32::from_rgb(168, 178, 192);
/// Text of values and names: near-white, since egui's default gray is too faint on the cards.
pub const VALUE_TEXT: egui::Color32 = egui::Color32::from_rgb(222, 226, 232);
/// Background of text fields: a dark gray close to the dropdowns.
pub const FIELD_FILL: egui::Color32 = egui::Color32::from_rgb(22, 25, 30);
pub const CARD_FILL: egui::Color32 = egui::Color32::from_rgb(31, 35, 42);
pub const CARD_STROKE: egui::Color32 = egui::Color32::from_rgb(54, 60, 72);

pub const ACCENT_INDIGO: egui::Color32 = egui::Color32::from_rgb(112, 146, 245);
pub const ACCENT_TEAL: egui::Color32 = egui::Color32::from_rgb(64, 190, 178);
pub const ACCENT_AMBER: egui::Color32 = egui::Color32::from_rgb(232, 168, 66);
pub const ACCENT_CORAL: egui::Color32 = egui::Color32::from_rgb(230, 118, 96);
pub const ACCENT_STEEL: egui::Color32 = egui::Color32::from_rgb(110, 165, 220);
pub const ACCENT_VIOLET: egui::Color32 = egui::Color32::from_rgb(170, 128, 232);

/// Draw a collapsible rounded card with a subtle colored left accent strip.
pub fn section_card(
    ui: &mut egui::Ui,
    title: &str,
    accent: egui::Color32,
    id_salt: &str,
    default_open: bool,
    body: impl FnOnce(&mut egui::Ui),
) {
    let state_id = ui.make_persistent_id(id_salt);
    let mut is_open = ui
        .ctx()
        .data_mut(|d| d.get_persisted::<bool>(state_id).unwrap_or(default_open));

    egui::Frame::NONE
        .fill(CARD_FILL)
        .stroke(egui::Stroke::new(1.0, CARD_STROKE))
        .corner_radius(5.0)
        .inner_margin(egui::Margin::symmetric(7, 5))
        .show(ui, |ui| {
            ui.set_width(ui.available_width());
            let hdr_resp = ui
                .horizontal(|ui| {
                    let (bar_rect, _) =
                        ui.allocate_exact_size(egui::vec2(3.0, 13.0), egui::Sense::hover());
                    ui.painter().rect_filled(bar_rect, 1.5, accent);
                    // egui's default fonts have no triangle glyphs, so the chevron is painted.
                    let (icon_rect, icon_resp) =
                        ui.allocate_exact_size(egui::vec2(10.0, 10.0), egui::Sense::hover());
                    egui::collapsing_header::paint_default_icon(
                        ui,
                        if is_open { 1.0 } else { 0.0 },
                        &icon_resp.with_new_rect(icon_rect),
                    );
                    ui.add(egui::Label::new(egui::RichText::new(title).strong()).truncate())
                })
                .response;
            let click_rect = hdr_resp.rect;
            let interact = ui
                .interact(click_rect, state_id.with("hdr"), egui::Sense::click())
                .on_hover_cursor(egui::CursorIcon::PointingHand);
            if interact.clicked() {
                is_open = !is_open;
                ui.ctx().data_mut(|d| d.insert_persisted(state_id, is_open));
            }
            if is_open {
                ui.add_space(3.0);
                body(ui);
            }
        });
}

/// Draw a small text button in its own colors that lightens on hover and press.
/// A button with a fixed `fill` keeps that fill in every state, so these are painted by hand.
pub fn tinted_button(
    ui: &mut egui::Ui,
    text: &str,
    size: egui::Vec2,
    text_color: egui::Color32,
    fill: egui::Color32,
    corners: egui::CornerRadius,
) -> egui::Response {
    let (rect, resp) = ui.allocate_exact_size(size, egui::Sense::click());
    if ui.is_rect_visible(rect) {
        let (fill, stroke) = if resp.is_pointer_button_down_on() {
            (fill.lerp_to_gamma(text_color, 0.45), text_color)
        } else if resp.hovered() {
            (fill.lerp_to_gamma(text_color, 0.25), text_color)
        } else {
            (fill, CARD_STROKE)
        };
        ui.painter().rect(rect, corners, fill, egui::Stroke::new(1.0, stroke), egui::StrokeKind::Inside);
        ui.painter().text(
            rect.center(),
            egui::Align2::CENTER_CENTER,
            text,
            egui::FontId::proportional(15.0),
            text_color,
        );
    }
    resp.on_hover_cursor(egui::CursorIcon::PointingHand)
}

/// Draw the `×` button that removes a property, in the column at the end of each row.
pub fn clear_slot_button(ui: &mut egui::Ui, tooltip: &str) -> egui::Response {
    let size = egui::vec2(CLEAR_SLOT_WIDTH - ui.spacing().item_spacing.x, 20.0);
    let fill = egui::Color32::from_rgba_unmultiplied(230, 118, 96, 28);
    tinted_button(ui, "×", size, ACCENT_CORAL, fill, egui::CornerRadius::same(4)).on_hover_text(tooltip)
}

/// Draw the `+` button that ends an "add" row, in the same column as the `×` buttons above it.
pub fn add_slot_button(ui: &mut egui::Ui, tooltip: &str) -> egui::Response {
    let size = egui::vec2(CLEAR_SLOT_WIDTH - ui.spacing().item_spacing.x, 20.0);
    let fill = egui::Color32::from_rgba_unmultiplied(64, 190, 178, 28);
    tinted_button(ui, "+", size, ACCENT_TEAL, fill, egui::CornerRadius::same(4)).on_hover_text(tooltip)
}

/// Draw one property row with a fixed-width, right-aligned label and a value column.
pub fn prop_row(
    ui: &mut egui::Ui,
    label: &str,
    label_width: f32,
    add_value: impl FnOnce(&mut egui::Ui),
) {
    ui.horizontal(|ui| {
        if !label.is_empty() && label_width > 0.0 {
            ui.allocate_ui_with_layout(
                egui::vec2(label_width, 18.0),
                egui::Layout::right_to_left(egui::Align::Center),
                |ui| {
                    ui.add(
                        egui::Label::new(egui::RichText::new(label).color(MUTED_LABEL))
                            .truncate(),
                    );
                },
            );
        }
        add_value(ui);
    });
}

/// Draw the `ƒ` toggle that switches a property between a typed control and raw Julia code.
pub fn expr_toggle_button(ui: &mut egui::Ui, model: &mut EditorModel, key: &str, height: f32) -> bool {
    let active = model.expr_mode.contains(key);
    let (fill, text_col) = if active {
        (egui::Color32::from_rgb(40, 96, 92), egui::Color32::WHITE)
    } else {
        (egui::Color32::from_rgb(52, 58, 70), ACCENT_TEAL)
    };
    // Square left corners so the toggle reads as the end of the control before it.
    let corners = egui::CornerRadius { nw: 0, sw: 0, ne: 4, se: 4 };
    let size = egui::vec2(EXPR_TOGGLE_WIDTH, height);
    let hover = if active { "Show the control" } else { "Edit as Julia code" };
    let clicked = tinted_button(ui, "ƒ", size, text_col, fill, corners).on_hover_text(hover).clicked();
    if clicked {
        if active {
            model.expr_mode.remove(key);
        } else {
            model.expr_mode.insert(key.to_string());
        }
    }
    clicked
}

/// Draw a property control with the `ƒ` toggle joined to its right edge.
/// `control` receives the width it may use and returns its response.
fn with_expr_toggle(
    ui: &mut egui::Ui,
    model: &mut EditorModel,
    key: &str,
    control: impl FnOnce(&mut egui::Ui, &mut EditorModel, f32) -> egui::Response,
) {
    let w = (ui.available_width() - EXPR_TOGGLE_WIDTH).max(36.0);
    ui.scope(|ui| {
        ui.spacing_mut().item_spacing.x = 0.0;
        let left_only = egui::CornerRadius { nw: 4, sw: 4, ne: 0, se: 0 };
        let v = &mut ui.visuals_mut().widgets;
        for wv in [&mut v.inactive, &mut v.hovered, &mut v.active, &mut v.open] {
            wv.corner_radius = left_only;
        }
        let resp = control(ui, model, w);
        expr_toggle_button(ui, model, key, resp.rect.height().max(18.0));
    });
}

/// Draw a compact segmented pill selector, returning the clicked value when changed.
pub fn segmented_choice(
    ui: &mut egui::Ui,
    current: &str,
    options: &[(&str, &str)],
    accent: egui::Color32,
) -> Option<String> {
    let mut picked = None;
    let cur_trimmed = current.trim();
    let count = options.len().max(1) as f32;
    let spacing = ui.spacing().item_spacing.x;
    let total_w = ui.available_width().max(40.0);
    let btn_w = ((total_w - spacing * (count - 1.0)) / count).max(18.0);
    ui.horizontal(|ui| {
        for &(label, val) in options {
            let selected = cur_trimmed == val;
            let fill = if selected {
                egui::Color32::from_rgba_unmultiplied(accent.r(), accent.g(), accent.b(), 55)
            } else {
                egui::Color32::from_rgb(40, 45, 54)
            };
            let stroke = if selected {
                egui::Stroke::new(1.0, accent)
            } else {
                egui::Stroke::new(1.0, CARD_STROKE)
            };
            let txt_col = if selected {
                egui::Color32::WHITE
            } else {
                MUTED_LABEL
            };
            let btn = egui::Button::new(egui::RichText::new(label).small().color(txt_col))
                .fill(fill)
                .stroke(stroke)
                .min_size(egui::vec2(btn_w, 18.0));
            if ui.add(btn).clicked() && !selected {
                picked = Some(val.to_string());
            }
        }
    });
    picked
}

/// Draw a text input synced to `current_expr` via `model.drafts`, committing on Enter or focus loss.
pub fn expr_text_input(
    ui: &mut egui::Ui,
    model: &mut EditorModel,
    key: &str,
    current_expr: &str,
    width: f32,
) -> (Option<String>, egui::Response) {
    let draft = model
        .drafts
        .entry(key.to_string())
        .or_insert_with(|| current_expr.to_string());
    let resp = ui.add(
        egui::TextEdit::singleline(draft)
            .desired_width(width.max(44.0))
            .font(egui::TextStyle::Monospace),
    );
    let commit = resp.lost_focus() && ui.input(|i| i.key_pressed(egui::Key::Enter))
        || (resp.lost_focus() && draft.as_str() != current_expr);
    let trimmed = draft.trim().to_string();
    let out = (commit && !trimmed.is_empty() && trimmed != current_expr).then_some(trimmed);
    (out, resp)
}

/// Parse common Makie color expressions (`:steelblue`, `"#RRGGBB"`, `RGBf(...)`, `RGBAf(...)`).
pub fn parse_makie_color_expr(expr: &str) -> Option<[f32; 4]> {
    let s = expr.trim();
    if let Some(hex) = s
        .strip_prefix('"')
        .and_then(|t| t.strip_suffix('"'))
        .and_then(|t| t.strip_prefix('#'))
    {
        if hex.len() == 6 || hex.len() == 8 {
            let r = u8::from_str_radix(&hex[0..2], 16).ok()? as f32 / 255.0;
            let g = u8::from_str_radix(&hex[2..4], 16).ok()? as f32 / 255.0;
            let b = u8::from_str_radix(&hex[4..6], 16).ok()? as f32 / 255.0;
            let a = if hex.len() == 8 {
                u8::from_str_radix(&hex[6..8], 16).ok()? as f32 / 255.0
            } else {
                1.0
            };
            return Some([r, g, b, a]);
        }
    }
    for prefix in ["RGBAf(", "RGBA(", "RGBf(", "RGB("] {
        if let Some(inner) = s.strip_prefix(prefix).and_then(|t| t.strip_suffix(')')) {
            let nums: Vec<f32> = inner
                .split(',')
                .filter_map(|p| p.trim().parse::<f32>().ok())
                .collect();
            if nums.len() == 3 {
                return Some([nums[0], nums[1], nums[2], 1.0]);
            }
            if nums.len() == 4 {
                return Some([nums[0], nums[1], nums[2], nums[3]]);
            }
        }
    }
    let name = s.trim_start_matches(':').trim_matches('"').to_lowercase();
    let named = match name.as_str() {
        "black" => [0.0, 0.0, 0.0, 1.0],
        "white" => [1.0, 1.0, 1.0, 1.0],
        "transparent" => [0.0, 0.0, 0.0, 0.0],
        "red" => [1.0, 0.0, 0.0, 1.0],
        "green" => [0.0, 0.5, 0.0, 1.0],
        "blue" => [0.0, 0.0, 1.0, 1.0],
        "cyan" => [0.0, 1.0, 1.0, 1.0],
        "magenta" => [1.0, 0.0, 1.0, 1.0],
        "yellow" => [1.0, 1.0, 0.0, 1.0],
        "steelblue" => [0.275, 0.510, 0.706, 1.0],
        "dodgerblue" => [0.118, 0.565, 1.0, 1.0],
        "royalblue" => [0.255, 0.412, 0.882, 1.0],
        "crimson" => [0.863, 0.078, 0.235, 1.0],
        "firebrick" => [0.698, 0.133, 0.133, 1.0],
        "orange" => [1.0, 0.647, 0.0, 1.0],
        "darkorange" => [1.0, 0.549, 0.0, 1.0],
        "forestgreen" => [0.133, 0.545, 0.133, 1.0],
        "teal" => [0.0, 0.502, 0.502, 1.0],
        "purple" => [0.502, 0.0, 0.502, 1.0],
        "gray" | "grey" => [0.5, 0.5, 0.5, 1.0],
        "gray10" => [0.1, 0.1, 0.1, 1.0],
        "gray90" => [0.9, 0.9, 0.9, 1.0],
        "lightgray" | "lightgrey" => [0.827, 0.827, 0.827, 1.0],
        "darkgray" | "darkgrey" => [0.663, 0.663, 0.663, 1.0],
        "slategray" | "slategrey" => [0.439, 0.502, 0.565, 1.0],
        "navy" => [0.0, 0.0, 0.502, 1.0],
        "tomato" => [1.0, 0.388, 0.278, 1.0],
        "gold" => [1.0, 0.843, 0.0, 1.0],
        "plum" => [0.867, 0.627, 0.867, 1.0],
        "coral" => [1.0, 0.498, 0.314, 1.0],
        _ => return None,
    };
    Some(named)
}

/// Format an unmultiplied RGBA `[0..1; 4]` value into a clean Makie color expression.
pub fn format_rgba_expr(rgba: [f32; 4]) -> String {
    if (rgba[3] - 1.0).abs() < 0.01 {
        let r = (rgba[0].clamp(0.0, 1.0) * 255.0).round() as u8;
        let g = (rgba[1].clamp(0.0, 1.0) * 255.0).round() as u8;
        let b = (rgba[2].clamp(0.0, 1.0) * 255.0).round() as u8;
        format!("\"#{r:02x}{g:02x}{b:02x}\"")
    } else {
        format!(
            "RGBAf({:.3}, {:.3}, {:.3}, {:.3})",
            rgba[0].clamp(0.0, 1.0),
            rgba[1].clamp(0.0, 1.0),
            rgba[2].clamp(0.0, 1.0),
            rgba[3].clamp(0.0, 1.0)
        )
    }
}

fn colormap_stops(name: &str) -> [[u8; 3]; 5] {
    match name.trim().trim_start_matches(':').trim_matches('"') {
        "plasma" => [[13, 8, 135], [126, 3, 168], [204, 71, 120], [248, 149, 64], [240, 249, 33]],
        "inferno" => [[0, 0, 4], [87, 16, 110], [188, 55, 84], [249, 142, 9], [252, 255, 164]],
        "magma" => [[0, 0, 4], [81, 18, 124], [183, 55, 121], [252, 137, 97], [252, 253, 191]],
        "cividis" => [[0, 34, 78], [65, 77, 107], [124, 123, 120], [188, 175, 111], [254, 232, 56]],
        "turbo" => [[48, 18, 59], [40, 188, 235], [164, 252, 60], [251, 126, 33], [122, 4, 3]],
        "coolwarm" => [[59, 76, 192], [124, 159, 249], [221, 221, 221], [244, 154, 123], [180, 4, 38]],
        "RdBu" => [[103, 0, 31], [214, 96, 77], [247, 247, 247], [67, 147, 195], [5, 48, 97]],
        "grays" => [[15, 15, 15], [75, 75, 75], [135, 135, 135], [195, 195, 195], [245, 245, 245]],
        "thermal" => [[4, 35, 51], [67, 50, 128], [165, 67, 102], [238, 136, 54], [251, 238, 108]],
        "haline" => [[42, 24, 108], [33, 98, 141], [44, 159, 132], [148, 211, 90], [253, 238, 136]],
        "batlow" => [[1, 25, 89], [36, 91, 96], [111, 128, 55], [211, 146, 126], [250, 204, 250]],
        "balance" => [[24, 28, 67], [68, 130, 195], [241, 236, 235], [197, 83, 68], [60, 9, 18]],
        "roma" => [[126, 23, 0], [199, 133, 55], [190, 212, 182], [65, 145, 182], [2, 49, 152]],
        "vik" => [[0, 18, 97], [84, 155, 208], [235, 234, 231], [199, 108, 63], [89, 0, 7]],
        _ => [[68, 1, 84], [59, 82, 139], [33, 145, 140], [94, 201, 98], [253, 231, 37]],
    }
}

/// Draw a 5-stop colormap gradient strip preview inside `rect`.
pub fn draw_colormap_strip(painter: &egui::Painter, rect: egui::Rect, name: &str) {
    let stops = colormap_stops(name);
    let n = stops.len() as f32;
    let bw = rect.width() / n;
    for (i, c) in stops.iter().enumerate() {
        let br = egui::Rect::from_min_max(
            egui::pos2(rect.min.x + i as f32 * bw, rect.min.y),
            egui::pos2(rect.min.x + (i + 1) as f32 * bw, rect.max.y),
        );
        let col = egui::Color32::from_rgb(c[0], c[1], c[2]);
        painter.rect_filled(br, if i == 0 || i + 1 == stops.len() { 1.5 } else { 0.0 }, col);
    }
    painter.rect_stroke(rect, 1.5, egui::Stroke::new(0.8, CARD_STROKE), egui::StrokeKind::Inside);
}

/// Property row for colors (picker swatch, or Julia code when `ƒ` is on).
pub fn color_or_expr_row(
    ui: &mut egui::Ui,
    model: &mut EditorModel,
    key: &str,
    label: &str,
    current_expr: &str,
    is_literal: bool,
) -> Option<String> {
    let rgba = parse_makie_color_expr(current_expr);
    if !is_literal && rgba.is_none() {
        model.expr_mode.insert(key.to_string());
    }
    let mut out = None;
    prop_row(ui, label, LABEL_COL_WIDTH, |ui| {
        with_expr_toggle(ui, model, key, |ui, model, w| match rgba {
            Some(rgba) if !model.expr_mode.contains(key) => {
                ui.allocate_ui_with_layout(
                    egui::vec2(w, 20.0),
                    egui::Layout::left_to_right(egui::Align::Center),
                    |ui| {
                        ui.spacing_mut().item_spacing.x = 6.0;
                        let mut srgba = rgba.map(|c| (c.clamp(0.0, 1.0) * 255.0).round() as u8);
                        if ui.color_edit_button_srgba_unmultiplied(&mut srgba).changed() {
                            out = Some(format_rgba_expr(srgba.map(|c| c as f32 / 255.0)));
                        }
                        ui.add(
                            egui::Label::new(egui::RichText::new(current_expr).color(MUTED_LABEL))
                                .truncate(),
                        );
                        ui.add_space(ui.available_width());
                    },
                )
                .response
            }
            _ => {
                let (o, resp) = expr_text_input(ui, model, key, current_expr, w);
                out = o;
                resp
            }
        });
    });
    out
}

/// Property row for numeric values (`DragValue`, or Julia code when `ƒ` is on).
pub fn slider_or_expr_row(
    ui: &mut egui::Ui,
    model: &mut EditorModel,
    key: &str,
    label: &str,
    current_expr: &str,
    is_literal: bool,
    range: RangeInclusive<f64>,
    speed: f64,
) -> Option<String> {
    let parsed_num = current_expr.trim().parse::<f64>().ok();
    if !is_literal || parsed_num.is_none() {
        model.expr_mode.insert(key.to_string());
    }
    let mut out = None;
    prop_row(ui, label, LABEL_COL_WIDTH, |ui| {
        with_expr_toggle(ui, model, key, |ui, model, w| match parsed_num {
            Some(mut v) if !model.expr_mode.contains(key) => {
                let resp = ui.add_sized(
                    egui::vec2(w, 20.0),
                    egui::DragValue::new(&mut v).speed(speed).range(range),
                );
                if resp.changed() {
                    out = Some(if (v - v.round()).abs() < 1e-6 && speed >= 0.5 {
                        format!("{}", v.round() as i64)
                    } else {
                        format!("{:.3}", v)
                            .trim_end_matches('0')
                            .trim_end_matches('.')
                            .to_string()
                    });
                }
                resp
            }
            _ => {
                let (o, resp) = expr_text_input(ui, model, key, current_expr, w);
                out = o;
                resp
            }
        });
    });
    out
}

/// Draw a `ComboBox` of `choices`, with an optional painted preview left of each choice.
fn choice_combo(
    ui: &mut egui::Ui,
    key: &str,
    current: &str,
    choices: &[&str],
    width: f32,
    preview: Option<fn(&egui::Painter, egui::Rect, &str)>,
    out: &mut Option<String>,
) -> egui::Response {
    egui::ComboBox::from_id_salt(key)
        .selected_text(current)
        .width(width)
        .show_ui(ui, |ui| {
            for &choice in choices {
                ui.horizontal(|ui| {
                    if let Some(paint) = preview {
                        let (r, _) = ui.allocate_exact_size(egui::vec2(28.0, 9.0), egui::Sense::hover());
                        paint(ui.painter(), r, choice);
                    }
                    if ui.selectable_label(current == choice, choice).clicked() && choice != current {
                        *out = Some(choice.to_string());
                    }
                });
            }
        })
        .response
}

/// Property row for discrete choices (`ComboBox`, or Julia code when `ƒ` is on).
pub fn combo_or_expr_row(
    ui: &mut egui::Ui,
    model: &mut EditorModel,
    key: &str,
    label: &str,
    current_expr: &str,
    choices: &[&str],
) -> Option<String> {
    let trimmed = current_expr.trim();
    if !choices.contains(&trimmed) {
        model.expr_mode.insert(key.to_string());
    }
    let mut out = None;
    let lw = if label.is_empty() { 0.0 } else { LABEL_COL_WIDTH };
    prop_row(ui, label, lw, |ui| {
        with_expr_toggle(ui, model, key, |ui, model, w| {
            if model.expr_mode.contains(key) {
                let (o, resp) = expr_text_input(ui, model, key, current_expr, w);
                out = o;
                resp
            } else {
                choice_combo(ui, key, trimmed, choices, w, None, &mut out)
            }
        });
    });
    out
}

/// Property row for colormaps (`ComboBox` with gradient previews, or Julia code when `ƒ` is on).
pub fn colormap_or_expr_row(
    ui: &mut egui::Ui,
    model: &mut EditorModel,
    key: &str,
    label: &str,
    current_expr: &str,
    choices: &[&str],
) -> Option<String> {
    let trimmed = current_expr.trim();
    if !choices.contains(&trimmed) {
        model.expr_mode.insert(key.to_string());
    }
    let mut out = None;
    prop_row(ui, label, LABEL_COL_WIDTH, |ui| {
        with_expr_toggle(ui, model, key, |ui, model, w| {
            if model.expr_mode.contains(key) {
                let (o, resp) = expr_text_input(ui, model, key, current_expr, w);
                out = o;
                resp
            } else {
                let (srect, _) = ui.allocate_exact_size(egui::vec2(22.0, 10.0), egui::Sense::hover());
                draw_colormap_strip(ui.painter(), srect, trimmed);
                ui.add_space(4.0);
                let cw = (w - 26.0).max(36.0);
                choice_combo(ui, key, trimmed, choices, cw, Some(draw_colormap_strip), &mut out)
            }
        });
    });
    out
}

/// Property row for booleans (checkbox, or Julia code when `ƒ` is on).
pub fn bool_or_expr_row(
    ui: &mut egui::Ui,
    model: &mut EditorModel,
    key: &str,
    label: &str,
    current_expr: &str,
) -> Option<String> {
    let parsed_bool = match current_expr.trim() {
        "true" => Some(true),
        "false" => Some(false),
        _ => None,
    };
    if parsed_bool.is_none() {
        model.expr_mode.insert(key.to_string());
    }
    let mut out = None;
    prop_row(ui, label, LABEL_COL_WIDTH, |ui| {
        with_expr_toggle(ui, model, key, |ui, model, w| match parsed_bool {
            Some(mut flag) if !model.expr_mode.contains(key) => {
                ui.allocate_ui_with_layout(
                    egui::vec2(w, 20.0),
                    egui::Layout::left_to_right(egui::Align::Center),
                    |ui| {
                        if ui.checkbox(&mut flag, "").changed() {
                            out = Some(flag.to_string());
                        }
                        ui.add_space(ui.available_width());
                    },
                )
                .response
            }
            _ => {
                let (o, resp) = expr_text_input(ui, model, key, current_expr, w);
                out = o;
                resp
            }
        });
    });
    out
}

/// Property row for plain text and other Julia code.
pub fn text_or_expr_row(
    ui: &mut egui::Ui,
    model: &mut EditorModel,
    key: &str,
    label: &str,
    current_expr: &str,
) -> Option<String> {
    let mut out = None;
    let lw = if label.is_empty() { 0.0 } else { LABEL_COL_WIDTH };
    prop_row(ui, label, lw, |ui| {
        with_expr_toggle(ui, model, key, |ui, model, w| {
            let (o, resp) = expr_text_input(ui, model, key, current_expr, w);
            out = o;
            resp
        });
    });
    out
}

/// One choice in a [`fuzzy_pick`] list: its text, and a dim note to its right.
pub struct PickItem<'a> {
    pub label: &'a str,
    pub note: &'a str,
}

/// The places (char indices) in `label` of the letters of `query`, found in the same order and
/// ignoring case, or `None` when `label` lacks one of them. Spaces in `query` are ignored. This
/// matches `_fuzzy_match` in the browser's `ListPicker`, so filtering feels the same in both.
pub fn fuzzy_match(query: &str, label: &str) -> Option<Vec<usize>> {
    let mut found = Vec::new();
    let mut rest = label.chars().enumerate();
    for q in query.chars().filter(|c| !c.is_whitespace()) {
        let q: String = q.to_lowercase().collect();
        loop {
            let (i, c) = rest.next()?;
            if c.to_lowercase().collect::<String>() == q {
                found.push(i);
                break;
            }
        }
    }
    Some(found)
}

#[derive(Clone, Default)]
struct PickState {
    query: String,
    cursor: usize,
}

/// What the user picked in a [`fuzzy_popup`]: an item, by its index, or the text they typed.
pub enum Pick {
    Item(usize),
    Code(String),
}

/// Open a search field over a scrolling list of `items` at a click on `button`: typing filters the
/// list with [`fuzzy_match`], the arrow keys move, and Enter or a click picks. With `code`, the
/// search field starts with that text, and the user can also pick a text that matches no item, such
/// as Julia code. `egui::Popup::open_id` opens the list `popup_id` without a click.
pub fn fuzzy_popup(
    ui: &mut egui::Ui,
    button: &egui::Response,
    popup_id: egui::Id,
    items: &[PickItem],
    code: Option<&str>,
) -> Option<Pick> {
    let mut picked = None;
    let shown = egui::Popup::from_toggle_button_response(button)
        .id(popup_id)
        .close_behavior(egui::PopupCloseBehavior::CloseOnClickOutside)
        .width(220.0)
        .show(|ui| {
            ui.visuals_mut().extreme_bg_color = FIELD_FILL;
            let mut state: PickState = ui
                .data(|d| d.get_temp(popup_id))
                .unwrap_or_else(|| PickState { query: code.unwrap_or_default().to_string(), cursor: 0 });
            let mut shown: Vec<(usize, Vec<usize>)> = items
                .iter()
                .enumerate()
                .filter_map(|(i, it)| fuzzy_match(&state.query, it.label).map(|m| (i, m)))
                .collect();
            // Tighter matches first: the letters closest together, then the earliest.
            shown.sort_by_key(|(_, m)| match (m.first(), m.last()) {
                (Some(&a), Some(&b)) => (b - a, a),
                _ => (0, 0),
            });
            // Take the arrow keys and Enter before the search field sees them.
            let (down, up, enter) = ui.input_mut(|i| {
                (
                    i.consume_key(egui::Modifiers::NONE, egui::Key::ArrowDown),
                    i.consume_key(egui::Modifiers::NONE, egui::Key::ArrowUp),
                    i.consume_key(egui::Modifiers::NONE, egui::Key::Enter),
                )
            });
            if down {
                state.cursor += 1;
            }
            if up {
                state.cursor = state.cursor.saturating_sub(1);
            }
            state.cursor = state.cursor.min(shown.len().saturating_sub(1));

            ui.horizontal(|ui| {
                let field = ui.add(
                    egui::TextEdit::singleline(&mut state.query)
                        .hint_text("Type to filter")
                        .desired_width(ui.available_width() - 56.0),
                );
                field.request_focus();
                if field.changed() {
                    state.cursor = 0;
                }
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    ui.label(
                        egui::RichText::new(format!("{} of {}", shown.len(), items.len()))
                            .color(MUTED_LABEL)
                            .small(),
                    );
                });
            });
            let typed = state.query.trim().to_string();
            let use_typed = code.is_some() && shown.is_empty() && !typed.is_empty();
            if use_typed && (ui.button("Use as code").clicked() || enter) {
                picked = Some(Pick::Code(typed));
            } else if enter {
                picked = shown.get(state.cursor).map(|(i, _)| Pick::Item(*i));
            }

            let font = egui::TextStyle::Body.resolve(ui.style());
            let text_col = VALUE_TEXT;
            egui::ScrollArea::vertical().max_height(220.0).show(ui, |ui| {
                for (row, (i, letters)) in shown.iter().enumerate() {
                    let mut job = egui::text::LayoutJob::default();
                    for (ci, ch) in items[*i].label.chars().enumerate() {
                        let color = if letters.contains(&ci) { ACCENT_TEAL } else { text_col };
                        job.append(&ch.to_string(), 0.0, egui::TextFormat::simple(font.clone(), color));
                    }
                    let galley = ui.fonts_mut(|f| f.layout_job(job));
                    let (r, resp) = ui.allocate_exact_size(
                        egui::vec2(ui.available_width(), galley.size().y + 8.0),
                        egui::Sense::click(),
                    );
                    if row == state.cursor || resp.hovered() {
                        ui.painter().rect_filled(r, 3.0, egui::Color32::from_rgb(45, 74, 71));
                    }
                    // The note stays right of the label, cut off where it would reach it.
                    let note_clip = r.shrink(2.0).with_min_x(r.left() + galley.size().x + 20.0);
                    ui.painter().galley(r.left_center() - egui::vec2(-6.0, galley.size().y / 2.0), galley, text_col);
                    ui.painter().with_clip_rect(note_clip).text(
                        r.right_center() - egui::vec2(6.0, 0.0),
                        egui::Align2::RIGHT_CENTER,
                        items[*i].note,
                        egui::TextStyle::Small.resolve(ui.style()),
                        MUTED_LABEL,
                    );
                    if row == state.cursor && (down || up) {
                        resp.scroll_to_me(None);
                    }
                    if resp.on_hover_cursor(egui::CursorIcon::PointingHand).clicked() {
                        picked = Some(Pick::Item(*i));
                    }
                }
            });
            ui.data_mut(|d| d.insert_temp(popup_id, state));
        });
    if picked.is_some() {
        egui::Popup::close_id(ui.ctx(), popup_id);
    }
    // The next opening starts with an empty search field, or with `code`.
    if picked.is_some() || shown.is_none() {
        ui.data_mut(|d| d.remove::<PickState>(popup_id));
    }
    picked
}

/// Draw the field of one role of a mapping, such as `x`: the role, then the column or the Julia code
/// that it maps, or an empty `value`. A click opens the list of `columns`, and the `×` of a field that
/// is `removable` removes it. Returns the new value, which is empty for a removed one.
pub fn mapping_field(
    ui: &mut egui::Ui,
    popup_id: egui::Id,
    role: &str,
    value: &str,
    columns: &[PickItem],
    width: f32,
    removable: bool,
) -> Option<String> {
    let height = ui.spacing().interact_size.y;
    let (rect, button) = ui.allocate_exact_size(egui::vec2(width, height), egui::Sense::click());
    // Painted like egui's ComboBox, so both kinds of dropdown look the same.
    let open = egui::Popup::is_id_open(ui.ctx(), popup_id);
    let wv = if open { ui.visuals().widgets.open } else { *ui.style().interact(&button) };
    ui.painter().rect(rect, wv.corner_radius, wv.weak_bg_fill, wv.bg_stroke, egui::StrokeKind::Inside);
    let font = egui::TextStyle::Body.resolve(ui.style());
    let left = rect.left_center() + egui::vec2(6.0, 0.0);
    let role_rect = ui.painter().text(left, egui::Align2::LEFT_CENTER, role, font.clone(), MUTED_LABEL);
    let start = egui::pos2(role_rect.right() + 6.0, rect.center().y);
    let end = rect.right() - 18.0;
    let is_column = columns.iter().any(|c| c.label == value);
    // A long value loses its start: the end tells `:data.Voltage_V`, shown as `…Voltage_V`, from
    // `:data.Current_A`.
    let name_start = value.rfind('.').filter(|_| is_column).map_or(0, |i| value[..i].chars().count());
    let mut shown = value.to_string();
    let mut cut = 0;
    let text_width = |ui: &egui::Ui, text: &str| {
        ui.fonts_mut(|f| f.layout_no_wrap(text.to_string(), font.clone(), VALUE_TEXT).size().x)
    };
    while text_width(ui, &shown) > end - start.x && cut < value.chars().count() {
        cut = (cut + 1).max(name_start + 1);
        shown = format!("…{}", value.chars().skip(cut).collect::<String>());
    }
    ui.painter().text(start, egui::Align2::LEFT_CENTER, shown, font.clone(), wv.text_color());

    let mut changed = None;
    let mark = egui::Rect::from_center_size(egui::pos2(rect.right() - 10.0, rect.center().y), egui::vec2(16.0, height));
    if removable {
        let remove = ui
            .interact(mark, popup_id.with("remove"), egui::Sense::click())
            .on_hover_cursor(egui::CursorIcon::PointingHand)
            .on_hover_text("Remove");
        let color = if remove.hovered() { ACCENT_CORAL } else { MUTED_LABEL };
        ui.painter().text(mark.center(), egui::Align2::CENTER_CENTER, "×", font, color);
        if remove.clicked() {
            changed = Some(String::new());
        }
    } else {
        let c = mark.center();
        ui.painter().add(egui::Shape::convex_polygon(
            vec![c + egui::vec2(-4.5, -2.5), c + egui::vec2(4.5, -2.5), c + egui::vec2(0.0, 3.0)],
            wv.fg_stroke.color,
            egui::Stroke::NONE,
        ));
    }
    let mut button = button.on_hover_cursor(egui::CursorIcon::PointingHand);
    if cut > 0 {
        button = button.on_hover_text(value);
    }
    // The search field of a column starts empty, and that of Julia code with the code, to edit it.
    let code = if is_column { "" } else { value };
    match fuzzy_popup(ui, &button, popup_id, columns, Some(code)) {
        Some(Pick::Item(i)) => changed = Some(columns[i].label.to_string()),
        Some(Pick::Code(typed)) => changed = Some(typed),
        None => {}
    }
    changed.filter(|new| new != value || new.is_empty())
}
