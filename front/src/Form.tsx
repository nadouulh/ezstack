import { useState, type ChangeEvent } from "react"
import type { Machine } from "./App"

type FormProps = {
  onAdd: (machine: Machine) => void
}

const initialForm: Machine = {
  name: "",
  image: "",
  maxMemory: "",
  maxStorage: "",
}

function Form({ onAdd }: FormProps) {
  const [form, setForm] = useState<Machine>(initialForm)

  const handleChange = (e: ChangeEvent<HTMLInputElement>) => {
    const { name, value } = e.target
    setForm((prev) => ({ ...prev, [name]: value }))
  }

  const handleSubmit = () => {
    if (!form.name.trim()) return
    onAdd(form)
    setForm(initialForm)
  }

  return (
    <div>
      <h2>Create a VM</h2>
      <ul>
        <li>
          <label htmlFor="vm-name">vm name</label>
          <input
            type="text"
            name="name"
            id="vm-name"
            placeholder="my-vm-1"
            value={form.name}
            onChange={handleChange}
          />
        </li>
        <li>
          <label htmlFor="vm-image"> vm image</label>
          <input
            type="text"
            name="image"
            id="vm-image"
            value={form.image}
            onChange={handleChange}
          />
        </li>
        <li>
          <label htmlFor="vm-max-memory">vm max memory (MB)</label>
          <input
            type="number"
            name="maxMemory"
            id="vm-max-memory"
            value={form.maxMemory}
            onChange={handleChange}
          />
        </li>
        <li>
          <label htmlFor="vm-max-storage">vm max storage (MB)</label>
          <input
            type="number"
            name="maxStorage"
            id="vm-max-storage"
            value={form.maxStorage}
            onChange={handleChange}
          />
        </li>
        <li>
          <button type="button" onClick={handleSubmit}>
            Create instance
          </button>
        </li>
      </ul>
    </div>
  )
}

export default Form
