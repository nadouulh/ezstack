import type { Machine } from "./App"

type ListProps = {
  machines: Machine[]
}

function List({ machines }: ListProps) {
  return (
    <div>
      <h2>Machines List</h2>
      <ul>
        {machines.map((machine, index) => (
          <li key={index}>
            {machine.name} - {machine.image} ({machine.maxMemory} MB /{" "}
            {machine.maxStorage} MB)
          </li>
        ))}
      </ul>
    </div>
  )
}

export default List
