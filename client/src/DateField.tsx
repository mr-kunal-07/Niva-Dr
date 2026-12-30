import { useId, useLayoutEffect, useRef, useState } from "react";
import { CalendarDays } from "lucide-react";
import { date } from "./api";

// Keep the editable text separate from ISO dates used by the API and calendar.
function parseDate(text: string) {
  const parts = /^(\d{2})\/(\d{2})\/(\d{4})$/.exec(text);
  if (!parts) return "";
  const [, day, month, year] = parts;
  const iso = [year, month, day].join("-");
  const value = new Date(iso + "T00:00:00Z");
  // The Date constructor can roll 31 April into May.
  return Number.isFinite(value.getTime()) && value.toISOString().startsWith(iso)
    ? iso
    : "";
}

type DateFieldProps = {
  required?: boolean;
  label: string;
  name?: string;
  defaultValue: string;
  min: string;
  max?: string;
  onChange?: (iso: string) => void;
};

export function DateField({
  required = true,
  label,
  name,
  defaultValue,
  min,
  max,
  onChange,
}: DateFieldProps) {
  const id = useId();
  const input = useRef<HTMLInputElement>(null);
  const calendar = useRef<HTMLInputElement>(null);
  const [text, setText] = useState(() =>
    defaultValue ? date(defaultValue) : "",
  );
  const iso = parseDate(text);
  let error = "";
  if (text && !iso) error = "Enter a valid date in DD/MM/YYYY format.";
  else if (iso && iso < min)
    error = "Enter a date on or after " + date(min) + ".";
  else if (iso && max && iso > max)
    error = "Enter a date on or before " + date(max) + ".";

  useLayoutEffect(() => {
    input.current?.setCustomValidity(error);
  }, [error]);

  function update(value: string) {
    // Add separators on numeric keyboards, while allowing edits and backspace.
    const next = value
      .replace(/^(\d{2})(\d)/, "$1/$2")
      .replace(/^(\d{2}\/\d{2})(\d)/, "$1/$2");
    setText(next);
    onChange?.(parseDate(next));
  }

  function openCalendar() {
    const picker = calendar.current!;
    if (picker.showPicker) picker.showPicker();
    else picker.click();
  }

  return (
    <div className="date-field">
      <label htmlFor={id}>{label}</label>
      <div className="date-control">
        <input
          id={id}
          ref={input}
          type="text"
          inputMode="numeric"
          autoComplete="off"
          placeholder="DD/MM/YYYY"
          maxLength={10}
          value={text}
          onChange={(e) => update(e.currentTarget.value)}
          required={required}
        />
        <input
          ref={calendar}
          name={name}
          type="date"
          tabIndex={-1}
          aria-hidden="true"
          min={min}
          max={max || undefined}
          value={error ? "" : iso}
          onChange={(e) =>
            update(e.currentTarget.value ? date(e.currentTarget.value) : "")
          }
        />
        <button
          type="button"
          className="icon"
          aria-label={"Open calendar for " + label.replace(" *", "")}
          onClick={openCalendar}
        >
          <CalendarDays />
        </button>
      </div>
    </div>
  );
}
