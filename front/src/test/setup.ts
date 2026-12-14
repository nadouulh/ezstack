// Adds DOM matchers such as toBeInTheDocument() and toHaveValue() to expect()
import "@testing-library/jest-dom/vitest"
import { cleanup } from "@testing-library/react"
import { afterEach } from "vitest"

afterEach(() => {
  cleanup()
})
