import './language'
import { createRoot } from 'react-dom/client'
import './styles.css'
import { App } from './App'
import { Boundary } from './Boundary'

createRoot(document.getElementById('root')!).render(<Boundary><App /></Boundary>)
