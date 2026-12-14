import { render, screen } from "@testing-library/react"
import userEvent from "@testing-library/user-event"
import { describe, expect, it, vi } from "vitest"
import Form from "./Form"

describe("VM form", () => {
  it("submits the entered values and resets the form", async () => {
    const user = userEvent.setup()
    const onAdd = vi.fn()
    render(<Form onAdd={onAdd} />)

    await user.type(screen.getByLabelText(/vm name/i), "my-vm-1")
    await user.type(screen.getByLabelText(/vm image/i), "cirros")
    await user.type(screen.getByLabelText(/max memory/i), "512")
    await user.type(screen.getByLabelText(/max storage/i), "1024")
    await user.click(screen.getByRole("button", { name: /create instance/i }))

    expect(onAdd).toHaveBeenCalledWith({
      name: "my-vm-1",
      image: "cirros",
      maxMemory: "512",
      maxStorage: "1024",
    })
    expect(screen.getByLabelText(/vm name/i)).toHaveValue("")
  })

  it("does not submit without a name", async () => {
    const user = userEvent.setup()
    const onAdd = vi.fn()
    render(<Form onAdd={onAdd} />)

    await user.type(screen.getByLabelText(/vm image/i), "cirros")
    await user.click(screen.getByRole("button", { name: /create instance/i }))

    expect(onAdd).not.toHaveBeenCalled()
  })
})
