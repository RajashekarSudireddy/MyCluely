import { Navbar } from "../components/Navbar";
import { Hero } from "../components/Hero";
import { WorkspaceApp } from "../components/WorkspaceApp";
import { Features } from "../components/Features";
import { StatementMoment } from "../components/StatementMoment";
import { BuildArchitecture } from "../components/BuildArchitecture";
import { ModesPricing } from "../components/ModesPricing";
import { FAQ } from "../components/FAQ";
import { Footer } from "../components/Footer";

export default function Home() {
  return (
    <>
      <Navbar />
      <main id="top">
        <Hero />
        <WorkspaceApp />
        <Features />
        <StatementMoment />
        <BuildArchitecture />
        <ModesPricing />
        <FAQ />
      </main>
      <Footer />
    </>
  );
}
