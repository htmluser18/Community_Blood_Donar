export function App() {
  return (
    <main className="min-h-screen flex items-center justify-center p-6">
      <div className="max-w-lg w-full bg-white rounded-2xl shadow-sm border border-slate-200 p-8 text-center">
        <span className="inline-block px-3 py-1 text-xs font-semibold rounded-full bg-red-50 text-red-700 mb-3">
          Piece 1 Connected
        </span>
        <h1 className="text-2xl font-bold text-slate-900">
          Community Blood Donor Registry
        </h1>
        <p className="mt-2 text-sm text-slate-600">
          Frontend PWA shell, Express backend, and Supabase PostGIS foundation are ready.
        </p>
      </div>
    </main>
  );
}

export default App;
