import table from './translations.json'

/** The languages the app is written in. The English text is the key for the others. */
export const languages = { en: 'English', fr: 'Français', es: 'Español', de: 'Deutsch', it: 'Italiano' }
const columns = ['fr', 'es', 'de', 'it']
let column = -1

/** The chosen language, or for "system" the computer's own if the app has it. */
export function resolveLanguage(choice: string, system: string): string {
  const code = choice === 'system' ? system.slice(0, 2).toLowerCase() : choice
  return code in languages ? code : 'en'
}
export function setLanguage(code: string) { column = columns.indexOf(code) }
export const currentLanguage = () => (column < 0 ? 'en' : columns[column])
export function tr(text: string, ...args: unknown[]): string {
  const found = column < 0 ? undefined : (table as Record<string, string[]>)[text]?.[column]
  return (found || text).replace(/\{(\d)\}/g, (_, i) => String(args[i]))
}
