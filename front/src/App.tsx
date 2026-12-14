import { useState } from "react"
import Form from "./Form"
import List from "./List"

export type Machine = {
  name: string
  image: string
  maxMemory: string
  maxStorage: string
}

function App() {
  const [machines, setMachines] = useState<Machine[]>([])

  const addMachine = (machine: Machine) => {
    setMachines((prev) => [...prev, machine])
  }

  return (
    <div>
      <h1>Ezstack</h1>
      <Form onAdd={addMachine} />
      <List machines={machines} />
    </div>
  )
}

export default App
