import './language'
import { createRoot } from 'react-dom/client'
import './styles.css'
import { Boundary } from './Boundary'

// The same page draws the picture preview window (Quick Look), with nothing of the main window loaded.
const root = createRoot(document.getElementById('root')!)
if (location.hash === '#peek') void import('./PeekWindow').then(({ PeekWindow }) => root.render(<Boundary><PeekWindow /></Boundary>))
else void import('./App').then(({ App }) => root.render(<Boundary><App /></Boundary>))
