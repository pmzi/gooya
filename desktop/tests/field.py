"""A text field that keeps its content in a file, so a test can read what was typed."""
import sys
import tkinter

window = tkinter.Tk()
window.geometry("800x300")
field = tkinter.Text(window)
field.pack(fill="both", expand=True)
field.focus_force()


def save():
    with open(sys.argv[1], "w", encoding="utf-8") as out:
        out.write(field.get("1.0", "end-1c"))
    window.after(100, save)


save()
window.mainloop()
