import type { Metadata } from 'next';
import { ProjectDetailView } from '@/apps/web/marketplace/ProjectDetailView';
type Props={params:Promise<{slug:string}>};
export async function generateMetadata({params}:Props):Promise<Metadata>{const {slug}=await params;return {title:slug.replace(/-/g,' ')+' | EgvoX Project',robots:{index:true,follow:true}};}
export default async function MarketplaceProjectDetailPage({params}:Props){const {slug}=await params;return <ProjectDetailView slug={slug}/>;}
